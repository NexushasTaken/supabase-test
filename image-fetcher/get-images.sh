#!/usr/bin/env bash

set -euo pipefail

fix_filename() {
  printf '%s' "$1" | tr '/' '_'
}

run_or_cache() {
  local quiet=''
  if [[ "$1" == "-q" ]]; then
    quiet=1
    shift
  fi

  local filename="$1"; shift
  if [[ ! -f "$filename" ]]; then
    "$@" > "$filename"
  fi

  if [[ -z "$quiet" ]]; then
    cat "$filename"
  fi
}

query_content() {
  echo "$1" | jq -r "$2"
}

bytes_to_unit() {
  local bytes="$1"; shift
  local unit="$1"; shift
  case "$unit" in
    "GB")
      printf "%s" $(echo "scale=6; $bytes/(10000*100000)" | bc)
      ;;
    "MB"|*) # default
      printf "%s" $(echo "scale=6; $bytes/(1000*1000)" | bc)
      ;;
  esac
}

src=$(dirname $BASH_SOURCE)
aws_domain="public.ecr.aws/"
images_output="$src/images"
manifests_output="$src/manifests"
services_output="$src/services.json"

confirm=''
download=''
verbose=''

until [[ $# -eq 0 ]]; do
  case "$1" in
    --confirm)
      confirm=1; shift
      ;;
    -d|--download)
      download=1; shift
      ;;
    -v|--verbose)
      verbose=1; shift
      ;;
    *)
      shift
      ;;
  esac
done

run_or_cache -q "$services_output" npx supabase services -o json

images=$(jq -r '.[] | .name + ":" + .local' "$services_output")

total_bytes=0

mkdir -p "$images_output" "$manifests_output"

for image in $images; do
  tarball_file="$images_output/$(fix_filename "${image%:*}.tar")"
  manifest_file="$manifests_output/$(fix_filename $image).json"

  printf "%s\n" $image

  [[ "$image" == supabase/* ]] && image="$aws_domain$image"
  manifest=$(run_or_cache "$manifest_file" docker manifest inspect -v "$image")

  amd64_manifest=$(query_content "$manifest" '.[] | select(.Descriptor.platform.architecture == "amd64")')
  size=$(query_content "$amd64_manifest" '[ (.OCIManifest // .SchemaV2Manifest).layers.[].size ] | add')
  printf "%s\n" "  download size: $(bytes_to_unit "$size" "MB") MB"
  total_bytes=$(($total_bytes + $size))

  if [[ -f "$tarball_file" ]]; then
    printf "  tar : %s\n" "$tarball_file"
  elif [[ -n "$download" ]]; then
    printf "  downloading... %s" "$image"
    [[ -n "$verbose" ]] && printf "%s" "$tarball_file"
    printf "\n"
    cmd="crane pull '$image' '$tarball_file' --platform linux/amd64 || rm '$tarball_file'"
    echo $cmd
    [[ -n "$confirm" ]] && eval $cmd
  fi

  printf "\n"
done

total_gb=$(bytes_to_unit "$total_bytes" "GB")
echo "Total: $total_gb GB"
