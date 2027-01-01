#!/bin/zsh
# Read-only regression check for trusted local IVF files and per-frame MD5 lists.
emulate -L zsh
set -eu
setopt pipefail
(( EUID != 0 && $# == 1 )) || { print -u2 "Usage as normal user: zsh $0 VECTOR_DIRECTORY"; exit 2; }
unset DYLD_INSERT_LIBRARIES
ff=${FFMPEG:-$HOME/.local/bin/ffmpeg}
[[ -x "$ff" ]] || { print -u2 "Set FFMPEG to an executable path"; exit 2; }
files=("${1:A}"/*.ivf(N.))
(( ${#files} )) || { print -u2 "No IVF inputs"; exit 2; }
dir=$(mktemp -d "${TMPDIR:-/tmp}/vt-vectors.XXXXXXXX")
print "Logs: $dir"
failed=0
for f in "${files[@]}"; do
  name=${f:t}
  ref="$f.md5"
  fmt=nv12,format=yuv420p
  case "$name" in *b10*|vp92*|*10bit*) fmt=p010le,format=yuv420p10le;; esac
  if [[ -s "$ref" ]] &&
     awk 'NF {if(length($1)!=32 || $1~/[^0-9a-fA-F]/)exit 1; print tolower($1)}' "$ref" > "$dir/$name.expected" &&
     [[ -s "$dir/$name.expected" ]] &&
     "$ff" -nostdin -hide_banner -v verbose -xerror -hwaccel videotoolbox \
       -hwaccel_output_format videotoolbox_vld -i "$f" -map 0:v:0 \
       -vf "hwdownload,format=$fmt" -fps_mode passthrough -noautoscale \
       -f framemd5 - > "$dir/$name.frames" 2> "$dir/$name.log" &&
     awk -F, '/^0,/ {gsub(/[[:space:]]/,"",$NF);print tolower($NF)}' "$dir/$name.frames" > "$dir/$name.actual" &&
     cmp -s "$dir/$name.expected" "$dir/$name.actual"; then
    print -r -- "PASS $name $(awk 'END{print NR}' "$dir/$name.actual")"
  else
    print -ru2 -- "FAIL $name"
    failed=1
  fi
done
exit "$failed"
