#!/bin/sh
# taskflow の CRD から kubeconform 用の JSON Schema（.github/schemas/flow.tgy.io/*.json）を作る。
#
#   scripts/crd2schema.sh <crd.yaml> <出力先ディレクトリ>
set -eu

crd=$1
out=$2
json=$(mktemp)
trap 'rm -f "$json"' EXIT

yq -o=json -I=0 'select(.kind == "CustomResourceDefinition")' "$crd" > "$json"
[ -s "$json" ] || { echo "$crd: CustomResourceDefinition が無い" >&2; exit 1; }

kind=$(jq -r '.spec.names.kind | ascii_downcase' "$json")
for version in $(jq -r '.spec.versions[].name' "$json"); do
  schema=$(jq --indent 1 --arg v "$version" '
    def strip:
      if type == "object" then
        with_entries(select(.key | startswith("x-kubernetes-") | not) | .value |= strip)
      elif type == "array" then map(strip)
      else . end;
    # strict: properties を持つ階層すべてで、知らないキーを拒否する
    def closed:
      if type == "object" then
        map_values(closed) | if has("properties") then .additionalProperties = false else . end
      elif type == "array" then map(closed)
      else . end;
    .spec.versions[] | select(.name == $v) | .schema.openAPIV3Schema | strip | closed
    | . + {"$schema": "http://json-schema.org/schema#"}
  ' "$json")
  printf '%s' "$schema" > "$out/${kind}_${version}.json"
  echo "$out/${kind}_${version}.json"
done
