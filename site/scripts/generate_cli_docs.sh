#!/usr/bin/env bash
# Regenerate the generated part of site/content/developer/cli.mdx from the
# current `syncter --help` output. Hand-written text above the
# `{/* cli:generated:start */}` marker is kept unchanged.
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SITE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(cd "${SITE_DIR}/.." && pwd)"
OUT_FILE="${SITE_DIR}/content/developer/cli.mdx"
MARKER='{/* cli:generated:start */}'
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

if [[ ! -f "${OUT_FILE}" ]]; then
  echo "missing ${OUT_FILE}" >&2
  exit 1
fi
if ! grep -qF "${MARKER}" "${OUT_FILE}"; then
  echo "missing marker ${MARKER} in ${OUT_FILE}" >&2
  exit 1
fi

(cd "${REPO_ROOT}/go" && go build -o "${TMP_DIR}/syncter" ./cmd/syncter)
SYNCTER="${TMP_DIR}/syncter"

# Print subcommand names listed under "Available Commands:" in a help text.
subcommands() {
  awk '
    /^Available Commands:/ { in_cmds = 1; next }
    in_cmds && /^[[:space:]]*$/ { in_cmds = 0; next }
    in_cmds && /^  [a-zA-Z0-9_-]+[[:space:]]/ {
      line = $0
      sub(/^  /, "", line)
      sub(/[[:space:]].*$/, "", line)
      if (line != "help") print line
    }
  '
}

emit_command() {
  local -a args=("$@")
  local depth="${#args[@]}"
  local label="syncter"
  for part in "${args[@]}"; do
    label+=" ${part}"
  done
  local heading="###"
  if [[ "${depth}" -le 1 ]]; then
    heading="##"
  fi
  local help_text
  if [[ "${depth}" -eq 0 ]]; then
    help_text="$("${SYNCTER}" --help)"
  else
    help_text="$("${SYNCTER}" "${args[@]}" --help)"
  fi

  printf '%s %s\n\n````text\n' "${heading}" "${label}" >> "${TMP_DIR}/body.md"
  printf '%s\n' "${help_text}" | awk '{ lines[NR] = $0 } END { last = NR; while (last > 0 && lines[last] == "") last--; for (i = 1; i <= last; i++) print lines[i] }' >> "${TMP_DIR}/body.md"
  printf '````\n\n' >> "${TMP_DIR}/body.md"

  while IFS= read -r sub; do
    [[ -n "${sub}" ]] || continue
    if [[ "${depth}" -ge 3 ]]; then
      echo "warning: not descending past 3 levels at ${label} ${sub}" >&2
      continue
    fi
    emit_command "${args[@]}" "${sub}"
  done < <(printf '%s\n' "${help_text}" | subcommands)
}

: > "${TMP_DIR}/body.md"
emit_command

awk -v marker="${MARKER}" '
  BEGIN { done = 0 }
  {
    if (done) next
    print
    if ($0 == marker) {
      done = 1
      print ""
    }
  }
' "${OUT_FILE}" > "${TMP_DIR}/head.md"

cat "${TMP_DIR}/head.md" "${TMP_DIR}/body.md" > "${TMP_DIR}/cli.mdx"
# Trim trailing blank lines and ensure a single final newline.
awk 'NF { last = NR } { lines[NR] = $0 } END { for (i = 1; i <= last; i++) print lines[i] }' \
  "${TMP_DIR}/cli.mdx" > "${OUT_FILE}"
echo "wrote ${OUT_FILE}"
