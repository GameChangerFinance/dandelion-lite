#!/usr/bin/env bash
# Host helpers are copied into a disposable repository and use command shims.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root"
mkdir -p tests/ssl/.work
work=$(mktemp -d "$root/tests/ssl/.work/scripts.XXXXXX")
repo="$work/repo"
mkdir -p "$repo/scripts/ssl" "$repo/secrets/ssl"
chmod 0700 "$repo/secrets/ssl"
cp scripts/ssl/keygen.sh scripts/ssl/create-self-signed-ssl-and-apply.sh \
  scripts/ssl/check-ssl-status.sh "$repo/scripts/ssl/"
export TEST_CALLS="$work/docker-calls" TEST_DOCKER_RESULT=0
docker() {
    printf '%s\n' "$*" >> "$TEST_CALLS"
    case " $* " in
        *' config --format json '*) printf '%s\n' '{"services":{"haproxy":{"environment":{"TLS_ENABLED":"true","ACME_ENABLED":"true","MYADDR_DOMAIN":"fixture","MYADDR_TOKEN":"secret-value"}}}}' ;;
        *' ps -q haproxy '*) printf 'fixture-haproxy\n' ;;
        *' exec -T haproxy /scripts/ssl/haproxy-acme.sh status '*) printf '%s\n' '@myaddr/server Scheduled expires in 80d' ;;
        *) return "$TEST_DOCKER_RESULT" ;;
    esac
}
export -f docker
expect_failure() { if "$@" > "$work/out" 2> "$work/err"; then echo 'Expected failure' >&2; exit 1; fi; }

keygen="$repo/scripts/ssl/keygen.sh"
expect_failure "$keygen" 'bad/name' "$work/bad-"
test ! -e "$work/bad-server.pem"

create="$repo/scripts/ssl/create-self-signed-ssl-and-apply.sh"
"$create" fixture.example --compose-file docker-compose.yml --project-name fixture > "$work/out"
test -s "$repo/secrets/ssl/server.pem"
test "$(stat -c %a "$repo/secrets/ssl/server.pem")" = 600
test "$(stat -c %a "$repo/secrets/ssl")" = 700
test ! -e "$repo/secrets/ssl/server.pem.old.1"
grep -q 'restart haproxy' "$TEST_CALLS"

"$repo/scripts/ssl/check-ssl-status.sh" --compose-file docker-compose.yml --project-name fixture > "$work/out"
grep -q 'Mode: automatic MyAddr ACME.' "$work/out"
grep -q 'Active PEM: present' "$work/out"
grep -q '@myaddr/server Scheduled' "$work/out"
! grep -q 'secret-value' "$work/out"
grep -q 'exec -T haproxy /scripts/ssl/haproxy-acme.sh status' "$TEST_CALLS"

# Extract only the relevant functions, never source real startup code.
source <(sed -n '/^confirm_ssl_action() {/,/^}/p' "$root/scripts/dandoman.sh")
source <(sed -n '/^run_ssl_renew() {/,/^}/p' "$root/scripts/dandoman.sh")
source <(sed -n '/^run_ssl_status() {/,/^}/p' "$root/scripts/dandoman.sh")
source <(sed -n '/^process_args() {/,/^}/p' "$root/scripts/dandoman.sh")
source <(sed -n '/^main() {/,/^}/p' "$root/scripts/dandoman.sh")
confirm_ssl_action() { :; }
KLITE_HOME="$repo"
show_ui=false
printf 'PROJ_NAME=fixture\n' > "$repo/.env"
TEST_DOCKER_RESULT=23
set +e
main --ssl-renew > "$work/out" 2> "$work/err"
result=$?
set -e
test "$result" = 23
grep -q 'exec -T haproxy /scripts/ssl/haproxy-acme.sh renew' "$TEST_CALLS"
TEST_DOCKER_RESULT=0
main --ssl-renew > "$work/out"
grep -q 'Automatic SSL renewal was requested' "$work/out"
main --ssl-status > "$work/out"
grep -q 'SSL status' "$work/out"
cd "$root"

# Test the wizard's changed SSL choice, without its deployment/firewall steps.
source <(sed -n '/^update_env_var() {/,/^}/p' scripts/wizard.sh)
gum() { return "${TEST_CONFIRM:-0}"; }
export DOMAIN=myaddr.io MYADDR_TOKEN=fixture MYADDR_DOMAIN=fixture
for TEST_CONFIRM in 0 1; do
    cd "$repo"
    source <(sed -n '/^TLS_ENABLED=false$/,/^update_env_var ".env" "ACME_ENABLED"/p' "$root/scripts/wizard.sh") > "$work/out"
    if [ "$TEST_CONFIRM" = 0 ]; then
        grep -qx TLS_ENABLED=true .env
        grep -qx ACME_ENABLED=true .env
    else
        grep -qx TLS_ENABLED=false .env
        grep -qx ACME_ENABLED=false .env
    fi
done
cd "$root"

# DDNS keeps IP updates and excludes a stale TXT value only in automatic mode.
curl() {
    case "$*" in *api.ipify.org*) printf '192.0.2.1'; return ;; esac
    [ "$(cat)" = "$MYADDR_TOKEN" ]
    printf '%s\n' "$@" > "$TEST_CALLS"
    printf OK
}
export -f curl
export MYADDR_ACME_CHALLENGE=stale MYADDR_IP=192.0.2.2
ACME_ENABLED=true bash scripts/cron/myaddrdns/update.sh > "$work/out"
grep -Fxq ip=192.0.2.2 "$TEST_CALLS"
! grep -q acme_challenge "$TEST_CALLS"
ACME_ENABLED=false bash scripts/cron/myaddrdns/update.sh > "$work/out"
grep -Fxq acme_challenge=stale "$TEST_CALLS"

# Generate from the real entrypoint with only paths and cron executables isolated.
mkdir -p "$work/cron"
cp -R scripts/cron/cardano-graphql scripts/cron/dandelion-lite scripts/cron/koios-artifacts-1.3.2 \
    scripts/cron/duckdns scripts/cron/myaddrdns "$work/cron/"
crontab() { :; }
crond() { :; }
exec() { "$@"; }
source <(sed "s@/etc/cron.d/@$work/cron/@g" scripts/cron/entrypoint.sh) > "$work/out"
unset -f exec
! grep -qi certbot "$work/cron/init_cron"
grep -Fq '*/3 * * * * /scripts/cron/myaddrdns/update.sh' "$work/cron/init_cron"
if [ "${1:-}" = --regenerate-cron ]; then
    cp "$work/cron/init_cron" "$root/scripts/cron/init_cron"
else
    cmp "$work/cron/init_cron" "$root/scripts/cron/init_cron"
fi
diff -u <(git show 8452d05:configs/haproxy/haproxy.cfg | sed -n '/  # Manual IP blacklisting/,$p') \
    <(sed -n '/  # Manual IP blacklisting/,$p' configs/haproxy/haproxy.cfg)
# Exercise backup TLS policy in the same disposable repository and shim lifecycle.
(
    mkdir -p "$repo/scripts/docker" "$repo/scripts/lib" "$work/remote"
    cp scripts/lib/download-tls.sh "$repo/scripts/lib/"
    cp scripts/docker/{backup-sync,full-backup-sync,create-backup-checksum}.sh "$repo/scripts/docker/"
    printf 'synthetic backup payload\n' > "$work/remote/node-data.tar.gz"
    export BACKUP_REMOTE="$work/remote" BACKUP_CALLS="$work/backup-calls"
    export BACKUP_DOCKER_CALLS="$work/backup-docker-calls"
    cat > "$repo/.env" <<'ENV'
DLT=cardano
NETWORK=preprod
CARDANO_NODE_VERSION=11.0.1
CARDANO_DB_SYNC_VERSION=13.7.1.0
ENV
    env -u TLS_CHECK_OFF "$repo/scripts/docker/create-backup-checksum.sh" "$BACKUP_REMOTE" > "$work/out"
    docker() {
        echo called >> "$BACKUP_DOCKER_CALLS"
        case "$*" in
            'compose config --volumes') echo node-data ;;
            'volume inspect fixture_node-data') : ;;
            'volume ls -q') echo fixture_node-data ;;
            *) return 1 ;;
        esac
    }
    aria2c() {
        local arg cert= dest= out= url= http_proxy=
        for arg in "$@"; do
            case "$arg" in
                --check-certificate=*) cert=${arg#*=} ;;
                --dir=*) dest=${arg#*=} ;;
                --out=*) out=${arg#*=} ;;
                --http-proxy=*) http_proxy=${arg#*=} ;;
                http://*|https://*) url=$arg ;;
            esac
        done
        test -n "$cert" && test -n "$url" || return 1
        if [[ $url == https://* && $cert == true ]]; then
            test "$http_proxy" = http://127.0.0.1:0 || return 1
        else
            test -z "$http_proxy" || return 1
        fi
        printf '%s %s\n' "$out" "$cert" >> "$BACKUP_CALLS"
        if [[ ${BACKUP_REJECT_TLS:-false} == true && $cert == true ]]; then
            return 60
        fi
        if [[ ${BACKUP_CORRUPT_FIRST:-false} == true && $out == node-data.tar.gz && ! -e $BACKUP_CORRUPT_MARKER ]]; then
            : > "$BACKUP_CORRUPT_MARKER"
            printf 'stale resumed content\n' > "$dest/$out"
        else
            cp "$BACKUP_REMOTE/${url##*/}" "$dest/$out"
        fi
    }
    export -f docker aria2c
    unset TLS_CHECK_OFF
    for mode in absent empty false true invalid; do
        case "$mode" in
            absent) setting= ;;
            empty) setting='TLS_CHECK_OFF=' ;;
            *) setting="TLS_CHECK_OFF=$mode" ;;
        esac
        # The wrapper must export a value sourced from .env, not just inherit one.
        sed -i '/^TLS_CHECK_OFF=/d' "$repo/.env"
        [[ -z $setting ]] || printf '%s\n' "$setting" >> "$repo/.env"
        dest="$work/backup-$mode"
        mkdir -p "$dest"
        : > "$BACKUP_CALLS"
        "$repo/scripts/docker/full-backup-sync.sh" https://fixture.example/backups/ fixture_ "$dest" > "$work/out" 2> "$work/err"
        expected=true
        [[ $mode != true ]] || expected=false
        test "$(wc -l < "$BACKUP_CALLS")" = 4
        for file in READY MD5SUMS SHA256SUMS node-data.tar.gz; do
            grep -Fxq "$file $expected" "$BACKUP_CALLS"
        done
        (cd "$dest" && sha256sum -c SHA256SUMS) > "$work/checksums"
        test "$(find "$dest" -maxdepth 1 -name '*.tar.gz*' | wc -l)" = 1
        if [[ $mode == true ]]; then
            grep -q 'certificate verification is disabled' "$work/err"
        else
            test ! -s "$work/err"
        fi
        # A valid local payload is skipped on the second sync.
        : > "$BACKUP_CALLS"
        "$repo/scripts/docker/full-backup-sync.sh" https://fixture.example/backups/ fixture_ "$dest" > "$work/out" 2> "$work/err"
        test "$(wc -l < "$BACKUP_CALLS")" = 3
        # Direct helper calls use the process environment and work without .env loading.
        : > "$BACKUP_CALLS"
        TLS_CHECK_OFF="${setting#*=}" "$repo/scripts/docker/backup-sync.sh" https://fixture.example/backups/ fixture_node-data node-data "$dest" > "$work/out" 2> "$work/err"
        grep -Fxq "node-data.tar.gz $expected" "$BACKUP_CALLS"
    done
    # Retry after a stale resume must preserve the same opt-out for the payload.
    export BACKUP_CORRUPT_MARKER="$work/corrupted-once"
    : > "$BACKUP_CALLS"
    printf 'TLS_CHECK_OFF=true\n' >> "$repo/.env"
    BACKUP_CORRUPT_FIRST=true "$repo/scripts/docker/full-backup-sync.sh" https://fixture.example/backups/ fixture_ "$work/retry" > "$work/out" 2> "$work/err"
    test "$(grep -Fxc 'node-data.tar.gz false' "$BACKUP_CALLS")" = 2
    (cd "$work/retry" && sha256sum -c SHA256SUMS) > "$work/checksums"
    test "$(find "$work/retry" -maxdepth 1 -name '*.tar.gz*' | wc -l)" = 1
    # Explicit plaintext remains usable and warns even in strict mode.
    sed -i '/^TLS_CHECK_OFF=/d' "$repo/.env"
    printf 'TLS_CHECK_OFF=false\n' >> "$repo/.env"
    "$repo/scripts/docker/full-backup-sync.sh" http://fixture.example/backups/ fixture_ "$work/plain-http" > "$work/out" 2> "$work/err"
    grep -q 'HTTP download: data and credentials can be intercepted' "$work/err"
    (cd "$work/plain-http" && sha256sum -c SHA256SUMS) > "$work/checksums"
    # A certificate rejection must stop before volume discovery or local READY creation.
    sed -i '/^TLS_CHECK_OFF=/d' "$repo/.env"
    : > "$BACKUP_CALLS"
    : > "$BACKUP_DOCKER_CALLS"
    if BACKUP_REJECT_TLS=true "$repo/scripts/docker/full-backup-sync.sh" https://fixture.example/backups/ fixture_ "$work/rejected" > "$work/out" 2> "$work/err"; then
        echo 'Expected certificate rejection' >&2; exit 1
    fi
    grep -Fxq 'READY true' "$BACKUP_CALLS"
    test ! -s "$BACKUP_DOCKER_CALLS"
    test ! -e "$work/rejected/READY"
    for script in backup-sync full-backup-sync; do
        if "$repo/scripts/docker/$script.sh" > "$work/out" 2> "$work/err"; then
            echo 'Expected missing-argument failure' >&2; exit 1
        fi
        grep -q 'Example usage:' "$work/err"
    done
)
echo 'PASS: SSL helpers, generated cron and backup TLS defaults, opt-out, propagation, checksums and certificate rejection.'
