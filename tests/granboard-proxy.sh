#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
image=$(awk '/^FROM nginx:/ {print $2}' Dockerfile)
docker run --rm -i --network none --tmpfs /tmp:rw,noexec,nosuid,size=16m,mode=1777 --user nginx \
    --add-host newt:127.0.0.1 --add-host newt:::1 \
    -v "$PWD/docker:/fixtures:ro" \
    -v "$PWD/docker/granboard-proxy.conf:/etc/nginx/granboard-proxy.conf:ro" \
    "$image" sh -eu <<'TEST'
export GRANBOARD_LAN_CIDR=192.168.1.0/24
export GRANBOARD_HOST=127.0.0.1
# Serve a local status fixture behind the real access checks.
sed '/^http {/a\
    server { listen 8081; location / { return 200 "allowed"; } }
' /fixtures/nginx.conf > /tmp/test.conf

check_proxy() {
    GRANBOARD_TRUSTED_PROXY="$1" sh /fixtures/start-nginx.sh -c /tmp/test.conf
    result=$(wget -qO- --header "X-Real-IP: 192.168.1.50" http://127.0.0.1:8080/api/granboard/status 2>&1 || true)
    case "$result" in
        *"$2"*) ;;
        *) echo "Unexpected status for $1: $result" >&2; exit 1 ;;
    esac
    wget -qO- --header "X-Real-IP: 203.0.113.1" http://127.0.0.1:8080/api/granboard/status 2>&1 | grep -q '403'
    wget -qO- http://127.0.0.1:8080/api/granboard/status 2>&1 | grep -q '403'
    wget -S -qO- http://127.0.0.1:8080/ 2>&1 | grep -q "frame-ancestors 'none'"
    nginx -c /tmp/test.conf -s stop
    timeout 5 sh -c 'while [ -f /tmp/nginx.pid ]; do sleep 0.05; done'
}
check_proxy newt allowed
check_proxy missing.invalid 403
check_proxy 127.0.0.1 allowed
check_proxy 127.0.0.0/8 allowed
check_proxy 192.0.2.1 403

# Exercise DNS changes with the production foreground process and a local
# resolver fixture. Speed up only the monitor's polling loop.
echo 127.0.0.1 > /tmp/proxy-ip
GRANBOARD_TRUSTED_PROXY=newt sh -eu -c '
    getent() { while read -r ip; do echo "$ip STREAM newt"; done < /tmp/proxy-ip; }
    sleep() { /bin/sleep 0.2; }
    set -- -g "daemon off;" -c /tmp/test.conf
    . /fixtures/start-nginx.sh
' &
server=$!
wait_for_proxy() {
    for attempt in $(seq 1 50); do
        result=$(wget -qO- --header "X-Real-IP: 192.168.1.50" http://127.0.0.1:8080/api/granboard/status 2>&1 || true)
        case "$result" in *"$1"*) return 0 ;; esac
        sleep 0.1
    done
    echo "Expected $1 after DNS update, got $result" >&2
    exit 1
}
wait_for_proxy allowed
echo 192.0.2.1 > /tmp/proxy-ip
wait_for_proxy 403
echo 127.0.0.1 > /tmp/proxy-ip
wait_for_proxy allowed
: > /tmp/proxy-ip
wait_for_proxy 403
kill -QUIT "$server"
wait "$server"
TEST
