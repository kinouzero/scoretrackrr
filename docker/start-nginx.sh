#!/bin/sh
set -eu

export LC_ALL=C
granboard_host=${GRANBOARD_HOST:-granboard}
case "$granboard_host" in
    *[!a-zA-Z0-9_.-]*)
        printf '%s\n' 'GRANBOARD_HOST must be a hostname without a scheme, port, or path.' >&2
        exit 1
        ;;
esac

proxy_name=
resolve_proxy() {
    getent ahosts "$proxy_name" | awk '$2 == "STREAM" && $1 ~ /^[0-9a-fA-F.:]+$/ { print $1 }' | sort -u
}

trusted_proxy=${GRANBOARD_TRUSTED_PROXY:-}
lan_cidr=${GRANBOARD_LAN_CIDR:-}
case "$trusted_proxy" in
    *[!a-zA-Z0-9._:/-]*)
        printf '%s\n' 'Invalid GRANBOARD_TRUSTED_PROXY.' >&2
        exit 1 ;;
    ''|*:*|*/*) ;;
    *[!0-9.]*)
        if ! printf '%s\n' "$trusted_proxy" | grep -Eq '^[[:alnum:]_]([[:alnum:]_-]*[[:alnum:]_])?(\.[[:alnum:]_]([[:alnum:]_-]*[[:alnum:]_])?)*$'; then
            printf '%s\n' 'Invalid GRANBOARD_TRUSTED_PROXY hostname.' >&2
            exit 1
        fi
        proxy_name=$trusted_proxy
        trusted_proxy=$(resolve_proxy)
        ;;
esac

for address in $trusted_proxy "$lan_cidr"; do
    case "$address" in
        '') continue ;;
        *[!0-9a-fA-F.:/]*)
            printf '%s\n' 'GranBoard network settings must be IP addresses or CIDR ranges.' >&2
            exit 1 ;;
    esac
    if ! printf '%s\n' "$address" | grep -Eq '^[0-9a-fA-F.:]+(/[1-9][0-9]{0,2})?$'; then
        printf '%s\n' 'GranBoard network settings require an IP address or a nonzero CIDR prefix.' >&2
        exit 1
    fi
done

write_network() {
    if [ -n "$trusted_proxy" ] && [ -n "$lan_cidr" ]; then
        printf 'set_real_ip_from %s;\n' $trusted_proxy
        printf '%s\n' 'real_ip_header X-Real-IP;'
    fi
    printf '%s\n' 'geo $realip_remote_addr $granboard_trusted_proxy { default 0;'
    if [ -n "$trusted_proxy" ]; then printf '%s 1;\n' $trusted_proxy; fi
    printf '%s\n' '}' 'geo $remote_addr $granboard_lan { default 0;'
    if [ -n "$lan_cidr" ]; then printf '%s 1;\n' "$lan_cidr"; fi
    printf '%s\n' '}'
}

network=/tmp/scoretrackrr-granboard-network.conf
write_network > "$network"

# Only follow DNS for the foreground server. A failed lookup replaces the
# trusted addresses with an empty set until the service returns.
if [ -n "$proxy_name" ] && [ -n "$lan_cidr" ] && [ "${1:-}" = "-g" ] && [ "${2:-}" = "daemon off;" ]; then
    (
        while sleep 10; do
            updated=$(resolve_proxy)
            if [ "$updated" != "$trusted_proxy" ]; then
                trusted_proxy=$updated
                write_network > "$network.next"
                mv "$network.next" "$network"
                kill -HUP "$$"
            fi
        done
    ) &
fi

sed "s/@GRANBOARD_HOST@/$granboard_host/g" /etc/nginx/granboard-proxy.conf > /tmp/scoretrackrr-granboard.conf
exec nginx "$@"
