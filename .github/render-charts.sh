#!/usr/bin/env bash
# Renders every Helm chart an Argo CD Application deploys, with the chart
# version, release name, namespace and values files it names, and writes the
# manifests to stdout. A values change the chart rejects fails here instead
# of in Argo CD. Needs curl and docker.
set -euo pipefail
cd "$(dirname "$0")/.."

# The Helm that Argo CD (argocd/install/kustomization.yaml) renders with.
HELM_VERSION=v3.19.4
HELM_SHA256=759c656fbd9c11e6a47784ecbeac6ad1eb16a9e76d202e51163ab78504848862
YQ=mikefarah/yq:4.47.1@sha256:b9285dd3b0bea3c34d0c54415dd48d767dabd9644d489bd6e253660847b58419
KUBE_VERSION=1.32.3

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

retry() { "$@" || { sleep 30; "$@"; } || { sleep 60; "$@"; }; }

retry curl -sSfL -o "$work/helm.tar.gz" "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz"
echo "${HELM_SHA256}  $work/helm.tar.gz" | sha256sum -c - >&2
tar -xzf "$work/helm.tar.gz" -C "$work"
helm="$work/linux-amd64/helm"

# One line per chart source (yq prints empty lines for the other documents): chart, repo, version, release, namespace, values.
# shellcheck disable=SC2016 # $ns and $values are not shell variables
docker run --rm -v "$PWD:/repo:ro" -w /repo --entrypoint sh "$YQ" -c '
  yq -N "select(.kind == \"Application\") | .spec.destination.namespace as \$ns
    | (.spec.source, .spec.sources[]) | select(has(\"chart\"))
    | [.chart, .repoURL, .targetRevision, .helm.releaseName, \$ns,
       (.helm.valueFiles // [] | join(\",\") )]
    | @tsv" argocd/apps/*.yaml' | sed '/^$/d' > "$work/charts.tsv"
[ -s "$work/charts.tsv" ] || { echo "no Helm charts found in argocd/apps/" >&2; exit 1; }

while IFS=$'\t' read -r chart repo version release namespace values; do
  echo "rendering $chart $version" >&2
  args=()
  IFS=, read -ra files <<< "$values"
  for file in "${files[@]}"; do
    args+=(--values "${file#\$values/}")
  done
  mkdir "$work/$release"
  retry "$helm" pull "$chart" --repo "$repo" --version "$version" --destination "$work/$release" >&2
  "$helm" template "$release" "$work/$release"/*.tgz --namespace "$namespace" \
    --kube-version "$KUBE_VERSION" --include-crds "${args[@]}"
  echo "---"
done < "$work/charts.tsv"
