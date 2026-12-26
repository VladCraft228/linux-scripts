#!/usr/bin/env bash
set -euo pipefail

(( $# > 0 && $# <= 8 )) || exit 1
data_dir=${XDG_DATA_HOME:-"$HOME/.local/share"}
applications="$data_dir/applications"
IFS=: read -r -a data_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
data_dirs=("$data_dir" "${data_dirs[@]}")
ids=()
sources=()

for path in "$@"; do
  [[ $path == /* && ${path} == *.desktop && -f $path && -r $path ]] || exit 1
  source=$(realpath -- "$path")
  id=
  for dir in "${data_dirs[@]}"; do
    dir=$(realpath -m -- "$dir/applications")
    [[ $source == "$dir/"* ]] || continue
    relative=${source#"$dir/"}
    id=${relative//\//-}
    id=${id%.desktop}
    [[ $id =~ ^[a-zA-Z0-9_.-]{1,200}$ ]] || exit 1
    break
  done

  if [[ -n $id ]]; then
    sources+=("")
  else
    [[ $(stat -c %s -- "$source") -le 1048576 ]] || exit 1
    desktop-file-validate "$source" >/dev/null
    grep -Eq '^[[:space:]]*Type[[:space:]]*=[[:space:]]*Application[[:space:]]*$' "$source"
    checksum=$(printf '%s' "$source" | sha256sum)
    id="prychal-import-${checksum%% *}"
    sources+=("$source")
  fi
  ids+=("$id")
done

for index in "${!ids[@]}"; do
  source=${sources[index]}
  [[ -n $source ]] || continue
  mkdir -p -- "$applications"
  target="$applications/${ids[index]}.desktop"
  if [[ -f $target ]] && cmp -s -- "$source" "$target"; then
    continue
  fi
  temp=$(mktemp -- "$applications/.prychal-import.XXXXXXXX")
  trap 'rm -f -- "$temp"' EXIT
  cp -- "$source" "$temp"
  chmod 0644 -- "$temp"
  mv -fT -- "$temp" "$target"
  trap - EXIT
done
printf '%s\n' "${ids[@]}"
