#!/bin/sh
# kustomize/taskflow が固定するイメージ 2 つのビルド元 commit をレジストリのタグから引き、
# remote base の ?ref= と .github/schemas/flow.tgy.io を同じ commit に揃える。
#
#   scripts/align-taskflow.sh          揃えて、その組を aligned.txt に記録する
#   scripts/align-taskflow.sh --check  固定値が記録した組のままかだけを見る（レジストリ不要）
set -eu

file=kustomize/taskflow/kustomization.yaml
registry=registry.infra.tgy.io/tools
schemas=.github/schemas/flow.tgy.io
record=kustomize/taskflow/aligned.txt

# 1 行だけが一致することを求める。0 行や 2 行なら書式が変わっている。
extract() {
  value=$(sed -n "$2" "$file")
  if [ "$(printf '%s\n' "$value" | grep -c .)" != 1 ]; then
    echo "$file: $1 を 1 つに決められない" >&2
    return 1
  fi
  printf '%s\n' "$value"
}
controller=$(extract "controller の digest" 's|^ *newTag: latest@\(sha256:[0-9a-f]\{64\}\)$|\1|p')
sidecar=$(extract "agent-sidecar の digest" "s|^ *value: $registry/agent-sidecar:latest@\(sha256:[0-9a-f]\{64\}\)\$|\1|p")
ref=$(extract "?ref=" 's|^ *- https://github.com/Tsuguya-HC/taskflow//config/default?ref=\([0-9a-f]\{40\}\)$|\1|p')

if [ "${1:-}" = --check ]; then
  if [ "$(printf '%s\n' "$ref" "$controller" "$sidecar")" != "$(cat "$record")" ]; then
    echo "$file: ?ref= とイメージが、揃えた記録（$record）と違う。" >&2
    echo "scripts/align-taskflow.sh を実行する（Renovate の PR では taskflow-align が行う）。" >&2
    exit 1
  fi
  echo "taskflow $ref"
  exit 0
fi

tags=$(crane ls "$registry/taskflow")
commit=""
for tag in $(printf '%s\n' "$tags" | grep -E '^[0-9a-f]{40}$'); do
  [ "$(crane digest "$registry/taskflow:$tag")" = "$controller" ] || continue
  built=$(crane digest "$registry/agent-sidecar:$tag" 2>/dev/null) || continue
  if [ "$built" = "$sidecar" ]; then
    commit=$tag
    break
  fi
done
if [ -z "$commit" ]; then
  echo "controller と agent-sidecar が同じ commit のビルドではない。片方のビルドが終わる前に" >&2
  echo "作られた PR なら、Renovate が次に digest を更新したときに揃う。" >&2
  exit 1
fi
echo "taskflow $commit"

sed -i "s|config/default?ref=$ref\$|config/default?ref=$commit|" "$file"

crds=$(mktemp -d)
trap 'rm -rf "$crds"' EXIT
for name in tasks taskflows taskhandlers; do
  gh api -H 'Accept: application/vnd.github.raw' \
    "repos/Tsuguya-HC/taskflow/contents/config/crd/bases/flow.tgy.io_$name.yaml?ref=$commit" > "$crds/$name.yaml"
  "$(dirname "$0")/crd2schema.sh" "$crds/$name.yaml" "$schemas"
done

printf '%s\n' "$commit" "$controller" "$sidecar" > "$record"
