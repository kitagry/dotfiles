#!/usr/bin/env bash
# Tests for .local/bin/kubectl-ro. `kubectl` is replaced by a stub, so nothing touches a real cluster.
# usage: tests/kubectl-ro_test.sh
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/../.local/bin" && pwd)/kubectl-ro"
T=$(mktemp -d "${TMPDIR:-/tmp}/kubectl-ro-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
pass=0 fail=0

# The stub records its arguments (one per line) and the KUBERC it was started with.
cat >"$T/bin/kubectl" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$T/args"
echo "\${KUBERC-unset}" >"$T/kuberc"
STUB
chmod +x "$T/bin/kubectl"

run() {
  rm -f "$T/args" "$T/kuberc"
  PATH="$T/bin:$PATH" bash "$SCRIPT" "$@" >"$T/stdout" 2>"$T/stderr"
}
check() { # check <name> <condition exit status>
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi
}
# allowed <args...>: kubectl runs with exactly these arguments.
allowed() {
  run "$@"
  local status=$?
  [ "$status" -eq 0 ] && [ -f "$T/args" ] && [ "$(cat "$T/args")" = "$(printf '%s\n' "$@")" ]
  check "allowed: $*" $?
}
# rejected <args...>: kubectl never runs, exit 2 with a reason on stderr.
rejected() {
  run "$@"
  local status=$?
  [ "$status" -eq 2 ] && [ ! -f "$T/args" ] && grep -q "kubectl-ro:" "$T/stderr"
  check "rejected: $*" $?
}

# read-only verbs
allowed get pods
allowed get pods -o yaml
allowed get pods -A -w
allowed get pods -ojsonpath='{.items[*].status.phase}'
allowed get pods -l app=web -L tier
allowed describe pod web-0
allowed logs web-0 -f --tail 10
allowed logs -fp web-0 -c app
allowed top pod
allowed top node
allowed explain deployment.spec
allowed events --for pod/web-0
allowed api-resources
allowed api-versions
allowed version
allowed auth can-i delete pods
allowed auth whoami
allowed __complete get ''
allowed __completeNoDesc logs ''
allowed __complete ''
allowed __complete -n kube-system ge
allowed __complete -n kube-system auth can-i ''
# the last word of a completion is still being typed: a flag's value, a flag, or auth's subcommand
allowed __complete -n ''
allowed __complete --namespace ''
allowed __complete -
allowed __complete auth ''
allowed __complete auth -n ''
allowed __complete get pods -n ''
# completing a plugin's arguments runs kubectl_complete-<plugin> from PATH, and writes are refused anyway
rejected __complete foo ''
rejected __complete delete pod ''
rejected __complete --server https://example.com ''
rejected __complete -n kube-system delete ''
rejected __complete auth reconcile ''
rejected __complete auth -n x reconcile ''

# global flags before the verb
allowed -n kube-system get pods
allowed --namespace kube-system get pods
allowed --namespace=kube-system get pods
allowed -nkube-system get pods
allowed -n=kube-system get pods
allowed --context pay-dev -o yaml get pods
allowed -v 6 get pods
allowed --request-timeout 5s describe pod x
allowed --warnings-as-errors get pods
allowed -n kube-system auth can-i list pods

# writes and command execution
for verb in delete apply create replace patch edit label annotate scale autoscale \
  rollout set expose run exec attach cp port-forward proxy debug drain cordon uncordon \
  taint certificate config plugin kustomize wait diff completion alpha; do
  rejected "$verb" x
done
rejected rollout status deploy/web
rejected auth reconcile -f rbac.yaml
rejected auth
rejected auth -n kube-system
rejected config view
rejected config set-context x
rejected config use-context x

# raw requests
rejected get --raw /api/v1/namespaces/default/services/web:80/proxy/admin
rejected get --raw=/api
rejected get pods -- --raw /api

# a value-taking flag swallows the next word, so the verb is the word after it
rejected -n get delete pod x
rejected -n kube-system delete pod x
rejected --namespace get delete pod x
rejected auth -n can-i reconcile
rejected --insecure-skip-tls-verify delete pod x

# unknown flags and `--` before the verb: their arity is unknown, so the verb cannot be told
rejected --foo get pods
rejected -l app=web get pods
rejected -- get pods
rejected
rejected -n kube-system

# flags that send the credentials elsewhere, swap the identity, or reconfigure kubectl
rejected --server https://example.com get pods
rejected get pods --server=https://example.com
rejected get pods -s https://example.com
rejected get pods -As https://example.com
rejected get pods -shttps://example.com
rejected get pods --kubeconfig /tmp/other
rejected --kubeconfig=/tmp/other get pods
rejected get pods --token x
rejected get pods --as system:admin
rejected get pods --as-group system:masters
rejected get pods --proxy-url http://example.com
rejected get pods --insecure-skip-tls-verify
rejected get pods --kuberc /tmp/kuberc
rejected get pods --profile cpu --profile-output /tmp/x
rejected --cache-dir /tmp/x get pods
rejected get pods --cache-dir=/tmp/x
rejected __complete get pods --server https://example.com

# -f / -k read manifests from paths or URLs (or run kustomize); only `logs -f` (follow) is allowed
rejected get -f https://example.com/x.yaml
rejected get --filename=x.yaml
rejected describe -k ./overlay
rejected get -Rf ./dir

# output formats that read a template from a local path
rejected get pods -o go-template-file=/etc/hosts
rejected get pods -ojsonpath-file=/etc/hosts
rejected get pods --output=custom-columns-file=/etc/hosts
rejected get pods -o templatefile --template /etc/hosts

# klog flags of older kubectl versions write log files
rejected get pods --log-file=/tmp/x
rejected get pods --log-dir /tmp

# kuberc aliases / default flags cannot rewrite the command behind our back
run get pods
[ "$(cat "$T/kuberc")" = "off" ]; check "KUBERC=off" $?

# the rejection says what to do instead
run delete pod x
grep -q "delete" "$T/stderr"; check "reason names the verb" $?
grep -q "<ctx>-kubectl-write" "$T/stderr"; check "reason points to the write wrapper" $?

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
