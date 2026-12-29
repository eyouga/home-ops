#!/usr/bin/env bash
# renovate-merge.sh <pr> <app> [<comment file>] : merges one of Renovate's pull
# requests and watches it roll out (docs/operations.md, "Renovate rounds"). With
# --check instead of an app, it only says whether the pull request may be merged.
#
# It refuses a pull request that isn't Renovate's, is a draft or a rung, or has a
# check that isn't green, and any time outside 09:00-19:00. It refuses to start on
# a cluster that isn't healthy. Then: a snapshot if the app keeps data, the
# comment, the merge, Flux, and a wait until the pull request's own version
# runs and everything is healthy again. It never rolls back: exit 1 says what's wrong.
# <app> is the HelmRelease, as <namespace>/<name> when the two differ. For
# app-template it's `app-template`: every release that uses the chart is watched.
set -euo pipefail
pr=$1 comment=${3:-}
ns=${2%/*} app=${2#*/}
where=(-n "$ns")
[[ $app != app-template ]] || where=(-A)
repo=eyouga/home-ops
say() { printf '%s %s\n' "$(date +%T)" "$*"; }
die() {
  say "STOP: $*" >&2
  exit 1
}

# ---- May it be merged?
hour=$((10#$(TZ=Europe/Paris date +%H)))
((hour >= 9 && hour < 19)) || die "outside 09:00-19:00"
json=$(gh pr view "$pr" -R "$repo" --json author,state,isDraft,labels,headRefOid,title,statusCheckRollup)
q() { jq -r "$1" <<<"$json"; }
[[ $(q .author.login) == app/renovate ]] || die "#$pr isn't Renovate's"
[[ $(q .state) == OPEN ]] || die "#$pr isn't open"
[[ $(q .isDraft) == false ]] || die "#$pr is a draft"
[[ $(q '[.labels[].name] | index("rung")') == null ]] || die "#$pr is a rung"
# The admin role bypasses the ruleset, so GitHub wouldn't refuse a red one.
[[ $(q '[.statusCheckRollup[] | .name // .context] | index("checks")') != null ]] || die "#$pr has no CI result"
red=$(q '.statusCheckRollup[] | select((.conclusion // .state) != "SUCCESS") | .name // .context')
[[ -z $red ]] || die "#$pr: not green: $red"
sha=$(q .headRefOid)
say "#$pr may be merged: $(q .title)"
[[ $app != --check ]] || exit 0

# ---- Is the cluster healthy? Prints what isn't.
prom=/api/v1/namespaces/monitoring/services/http:kube-prometheus-stack-prometheus:9090/proxy/api/v1
k() { kubectl --request-timeout=20s "$@"; }
unhealthy() {
  k get kustomizations.kustomize.toolkit.fluxcd.io,helmreleases.helm.toolkit.fluxcd.io -A -o json | jq -r '
    .items[] | select(([.status.conditions[]? | select(.type == "Ready")][0].status != "True")
      or .status.observedGeneration != .metadata.generation) | "not ready: \(.kind) \(.metadata.name)"'
  k get --raw "$prom/query?query=probe_success" | jq -r '
    if (.data.result | length) == 0 then "no probes" else
    .data.result[] | select(.value[1] != "1") | "probe down: \(.metric.target // .metric.instance)" end'
  k get --raw "$prom/alerts" | jq -r '
    [.data.alerts[] | select(.state == "firing") | .labels.alertname] | unique[] | select(. != "Watchdog") | "firing: \(.)"'
}
bad=$(unhealthy) || die "can't read the cluster's health"
[[ -z $bad ]] || die "not healthy before merging: $bad"

# What must run afterwards: the new image digests, or the chart's new version.
added=$(gh api "repos/$repo/pulls/$pr/files" --jq '.[].patch' | sed -nE 's/^\+ *(tag|version): *//p')
digests=$(sed -nE 's/.*@(sha256:[0-9a-f]{64}).*/\1/p' <<<"$added" | sort -u)
chart=$([[ -n $digests ]] || sed -E 's/ .*//' <<<"$added")
[[ -n $digests || $chart =~ ^v?[0-9.]+$ ]] || die "#$pr: neither image digests nor one chart version: merge it by hand"
# The chart versions the releases run now, one a line.
versions() {
  k get hr "${where[@]}" -o json | jq -r --arg app "$app" '.items[]
    | select(.metadata.name == $app or .spec.chartRef.name == $app) | .status.history[0].chartVersion'
}
[[ -n $(versions) ]] || die "no HelmRelease $ns/$app"

# ---- Snapshot, comment, merge.
if [[ -n $(k get pvc "${where[@]}" -o name) || -n $(k get clusters.postgresql.cnpg.io -n databases "$app" --ignore-not-found -o name) ]]; then
  snap=pre-$app-pr$pr
  # shellcheck disable=SC2029 # expanded here on purpose
  ssh 192.168.1.80 "zfs snapshot fast/k8s@$snap fast/k8s-db@$snap" || die "no snapshot"
  say "snapshots @$snap"
fi
[[ -z $comment ]] || gh pr comment "$pr" -R "$repo" --body-file "$comment" >/dev/null
gh pr merge "$pr" -R "$repo" --squash --match-head-commit "$sha" || die "GitHub refused the merge"
say "merged"

# ---- Roll out: Flux, then the new version, then health twice in a row. Every
# layer reconciles by itself once Flux has the new commit.
commit=$(gh pr view "$pr" -R "$repo" --json mergeCommit --jq .mergeCommit.oid)
flux reconcile source git flux-system >/dev/null 2>&1 || say "Flux couldn't fetch yet"
applied() {
  k get kustomizations.kustomize.toolkit.fluxcd.io -A -o json | jq -e --arg c "$commit" '
    all(.items[] | select(.spec.sourceRef.name == "flux-system"); .status.lastAppliedRevision | endswith($c))' >/dev/null
}
running() {
  local spec d v
  if [[ -n $chart ]]; then
    v=$(versions) && [[ -n $v ]] || return 1
    while read -r d; do [[ $d == "$chart" || $d == "$chart+"* ]] || return 1; done <<<"$v"
    return
  fi
  spec=$(k get deploy,sts,ds,cronjob -n "$ns" -o json | jq -c '[.items[].spec]')
  for d in $digests; do [[ $spec == *"$d"* ]] || return 1; done
}
# A CronJob's app has no Deployment: nothing to wait for.
rolled() {
  k get deploy "${where[@]}" -o json | jq -e 'all(.items[]; .status.observedGeneration == .metadata.generation
    and (.status.updatedReplicas // 0) == .spec.replicas and (.status.readyReplicas // 0) == .spec.replicas
    and (.status.replicas // 0) == .spec.replicas)' >/dev/null
}
# Three restarts and down, or an image that can't be pulled, won't mend by waiting.
# Not by the reason alone: between two tries a crash loop often says "Error".
crashing() {
  k get pods "${where[@]}" -o json | jq -r '.items[] | .metadata.name as $p | .status
    | (.initContainerStatuses, .containerStatuses)[]?
    | (.state.waiting // .state.terminated // {}).reason as $r
    | select((.restartCount >= 3 and .state.running == null and .state.terminated.exitCode != 0) or $r == "ImagePullBackOff"
      or $r == "CreateContainerConfigError") | "\($p)/\(.name): \($r), \(.restartCount) restarts"'
}
end=$((SECONDS + 1200)) ok=0 bad="Flux hasn't applied it"
while ((ok < 2)); do
  ((SECONDS < end)) || die "after 20 minutes: $bad"
  sleep 15
  dead=$(crashing) || dead=
  [[ -z $dead ]] || die "$dead"
  if ! applied || ! running; then
    ok=0 bad="the new version isn't in $app yet"
  elif bad=$(unhealthy) && [[ -z $bad ]] && rolled; then
    ok=$((ok + 1))
  else
    ok=0 bad=${bad:-"$app's pods aren't ready"}
  fi
done
say "healthy on the new version"
