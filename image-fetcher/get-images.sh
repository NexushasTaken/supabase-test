#!/usr/bin/env bash

set -euo pipefail

fix_filename() {
  printf '%s' "$1" | tr '/' '_'
}

run_or_cache() {
  local filename="$1"; shift
  if [[ ! -f "$filename" ]]; then
    "$@" > "$filename"
  fi
  cat "$filename"
}

query_file() {
  echo "$1" | jq -r "$2"
}

services=$(run_or_cache "services.json" npx supabase services -o json)

images=$(query_file "$services" '.[] | .name + ":" + .local')
aws_domain="public.ecr.aws/"

total=0

images_output=images/
mkdir -p "$images_output"

for image in $images; do
  tarball_file="images/$(fix_filename "${image%:*}.tar")"
  manifest_file="manifests/$(fix_filename $image).json"

  printf "%s\n" $image

  [[ "$image" == supabase/* ]] && image="$aws_domain$image"
  manifest=$(run_or_cache "$manifest_file" docker manifest inspect -v "$image")

  amd64_manifest=$(query_file "$manifest" '.[] | select(.Descriptor.platform.architecture == "amd64")')
  size=$(query_file "$amd64_manifest" '[ (.OCIManifest // .SchemaV2Manifest).layers.[].size ] | add')
  printf "%s\n" "  size: $(printf '%.2f' "$(echo "scale=6; $size/(1000*1000)" | bc)") MB"
  total=$(($total + $size))

  if [[ ! -f "$tarball_file" ]]; then
    echo crane pull "$image" "$tarball_file" --platform linux/amd64 "||" rm "$tarball_file"
  fi
  tarball_size=$(stat -c%s "$tarball_file" 2> /dev/null || echo 0)
  tarball_size=$(echo "scale=6; $tarball_size/(1000*1000)" | bc)
  printf "  tar : %s -> %s\n" "$tarball_file" "$tarball_size"
done
total=$(echo "scale=3; $total/(10000*100000)" | bc)
echo "Total: $total GB"
