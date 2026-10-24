#!/usr/bin/env bash
set -euo pipefail

print_usage() {
	echo "Usage: $0 --path /path/to/repo"
	exit 2
}

REPO_PATH=""
while [ $# -gt 0 ]; do
	case "$1" in
		--path) REPO_PATH="$2"; shift 2 ;;
		-*) echo "Unknown flag: $1"; print_usage ;;
		*) echo "Unknown argument: $1"; print_usage ;;
	esac
done

if [ -z "${REPO_PATH}" ]; then
	print_usage
fi

if [ ! -d "${REPO_PATH}" ]; then
	echo "Path not found: ${REPO_PATH}" >&2
	exit 3
fi

cd "${REPO_PATH}"

has_cmd() {
	command -v "$1" >/dev/null 2>&1
}

RG="rg"
if ! has_cmd rg; then
	RG="grep -RIn"
fi

echo "Scanning repository: ${REPO_PATH}"
echo

# 1) Quick suspicious-pattern search
echo "== Suspicious pattern search (PHP, shell, terraform, dockerfiles) =="
PATTERNS=(
	"eval(base64_decode"
	"gzinflate("
	"base64_decode("
	"preg_replace\(.*/e"
	"shell_exec\("
	"exec\("
	"passthru\("
	"system\("
	"popen\("
	"proc_open\("
	"curl .*pipe to sh"
	"curl -sSL"
	"wget -qO-"
	"wget .* -O -"
	"bash -c"
	"nc -e"
	"/dev/tcp"
	"chmod 777"
	"chmod 0777"
	"openssl .*s_client"
	"ADD http://"
	"ADD https://"
	"RUN .*curl .*sh"
	"RUN .*wget .*sh"
	"null_resource.*provisioner"
	"remote-exec"
	"user_data"
)

for p in "${PATTERNS[@]}"; do
	if [ "${RG}" = "rg" ]; then
		rg -n --hidden --no-ignore -S --ignore-file .gitignore -e "${p}" || true
	else
		# grep fallback
		grep -RIn --line-number --binary-files=without-match -e "${p}" . || true
	fi
done

echo
# 2) WordPress uploads / unexpected PHP files
echo "== Look for PHP files in uploads or writable dirs (common backdoor vector) =="
if has_cmd rg; then
	rg --hidden --no-ignore -S --ignore-file .gitignore -g 'wp-content/**/uploads/**' -n --glob '!**/node_modules/**' '\.php$' || true
else
	find . -path '*/wp-content/*/uploads/*' -type f -name '*.php' -print || true
fi

echo
# 3) Dockerfile checks
echo "== Dockerfile suspicious lines =="
if has_cmd rg; then
	rg -n --hidden --no-ignore -S --ignore-file .gitignore -e 'ADD https?://' -e 'curl .*sh' -e 'wget .*sh' Dockerfile* || true
else
	grep -RIn --line-number -e 'ADD http' -e 'curl .*sh' -e 'wget .*sh' -- Dockerfile* || true
fi

echo
# 4) Terraform suspicious provisioners / remote exec
echo "== Terraform remote-exec / provisioner / user_data checks =="
if has_cmd rg; then
	rg -n --hidden --no-ignore -S --ignore-file .gitignore -e 'provisioner "remote-exec"' -e 'provisioner "local-exec"' -e 'user_data' -e 'remote-exec' -g '**/*.tf' || true
else
	grep -RIn --line-number -e 'provisioner "remote-exec"' -e 'user_data' -- **/*.tf || true
fi

echo
# 5) Search for large binary or archive files added to repo (possible payloads)
echo "== Large files > 5MB in repo tree =="
find . -type f -not -path './.git/*' -size +5M -ls || true

echo
# 6) Optional scanners
if has_cmd trivy; then
	echo "== Trivy filesystem scan (vulns / suspicious packages) =="
	trivy fs --no-progress --severity CRITICAL,HIGH,MEDIUM "${REPO_PATH}" || true
else
	echo "Trivy not installed; to install: https://aquasecurity.github.io/trivy/latest/"
fi

if has_cmd clamscan; then
	echo
	echo "== ClamAV scan =="
	clamscan -r --infected --no-summary "${REPO_PATH}" || true
else
	echo "ClamAV (clamscan) not installed."
fi

if [ -d .git ] && has_cmd git ]; then
	:
fi

echo
echo "Scan complete. If you see hits above, inspect the files directly (open them) for obfuscated code (long base64 strings, chained evals) and any network-fetching scripts."