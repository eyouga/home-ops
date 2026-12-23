#!/bin/sh
# The dashboard's init container (release.yaml). The image's own start runs
# supervisord as root, which Pod Security `restricted` refuses; this does what
# its init_react_envs.sh does, where a non-root container can write: the site,
# with the endpoints filled in, into /site, and its nginx server block, with
# the Content-Security-Policy it computes, into /site-conf. nginx.conf serves
# them on 8080.
set -eu
cp -R /usr/share/nginx/html/. /site/
sed -e 's#listen 80 #listen 8080 #' \
  -e 's#listen \[::\]:80 #listen [::]:8080 #' \
  -e 's#/usr/share/nginx/html#/site#g' \
  /etc/nginx/http.d/default.conf >/site-conf/default.conf
sed -e 's#/usr/share/nginx/html#/site#g' \
  -e 's#/etc/nginx/http.d/default.conf#/site-conf/default.conf#g' \
  /usr/local/init_react_envs.sh >/tmp/init_react_envs.sh
# Given a command, the script runs it at the end instead of reloading nginx.
exec bash /tmp/init_react_envs.sh true
