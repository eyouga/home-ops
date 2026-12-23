#!/usr/bin/env bash
# servarr-stable.sh <dir>: writes <dir>/<app>.json for each *arr, the list Renovate
# reads its versions from (custom.servarr-stable in .github/renovate.json5): the
# home-operations builds that upstream released as stable, with their digests.
# home-operations builds Servarr's develop feed, under tags that look the same
# for stable and develop builds (rule 17). A build counts when the commit of its
# upstream release is that of a release not marked pre-release: its build number
# can sit a few below the stable one's. .github/workflows/servarr-stable.yaml
# runs it daily and publishes the result on GitHub Pages.
set -euo pipefail
export LC_ALL=C # sort and join must agree on the order
out=${1:?usage: servarr-stable.sh <dir>}
mkdir -p "$out"
auth=()
if [ -n "${GITHUB_TOKEN:-}" ]; then auth=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
api() { curl -fsS "${auth[@]}" -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$1"; }

for pair in radarr:Radarr/Radarr sonarr:Sonarr/Sonarr lidarr:Lidarr/Lidarr prowlarr:Prowlarr/Prowlarr; do
  app=${pair%%:*} upstream=${pair#*:}
  # The 100 newest releases, a year or more of builds. Fails rather than quietly
  # missing the newest stable one.
  releases=$(api "$upstream/releases?per_page=100")
  latest=$(api "$upstream/releases/latest" | jq -r .tag_name)
  if ! jq -e --arg t "$latest" 'any(.[]; .tag_name == $t)' <<<"$releases" >/dev/null; then
    echo "$app: upstream's newest stable release, $latest, isn't among the 100 read" >&2
    exit 1
  fi
  # Each release whose commit a stable release shares: version, then date.
  stable=$(jq -r '
    [.[] | select(.draft | not) | select(.target_commitish | test("^[0-9a-f]{40}$"))] as $r
    | [$r[] | select(.prerelease | not) | .target_commitish] as $ok
    | $r[] | select(.target_commitish | IN($ok[])) | "\(.tag_name | ltrimstr("v"))\t\(.published_at)"' <<<"$releases")
  builds=$(crane ls "ghcr.io/home-operations/$app" | grep -E '^[0-9]+(\.[0-9]+){3}$')
  list=$(join -t $'\t' <(sort <<<"$stable") <(sort <<<"$builds"))
  if [ -z "$list" ]; then
    echo "$app: no home-operations build is a stable release" >&2
    exit 1
  fi
  while IFS=$'\t' read -r version date; do
    digest=$(crane digest "ghcr.io/home-operations/$app:$version")
    jq -n --arg v "$version" --arg d "$digest" --arg t "$date" \
      '{version: $v, digest: $d, releaseTimestamp: $t}'
  done <<<"$list" | jq -s --arg src "https://github.com/$upstream" \
    '{sourceUrl: $src, releases: .}' >"$out/$app.json"
  echo "$app: $(wc -l <<<"$list" | tr -d ' ') stable builds, the newest $(cut -f1 <<<"$list" | sort -V | tail -1)"
done
