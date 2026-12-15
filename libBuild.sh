#!/usr/bin/env bash

set -Eeuo pipefail

REGIONS=(
  sa-east-1
  # me-central-1
  # me-south-1
  eu-central-2
  eu-north-1
  eu-south-2
  eu-west-3
  eu-south-1
  eu-west-2
  eu-west-1
  eu-central-1
  ca-central-1
  ca-west-1
  ap-northeast-1
  ap-southeast-2
  ap-southeast-1
  ap-northeast-2
  ap-northeast-3
  ap-south-1
  ap-south-2
  ap-southeast-4
  ap-southeast-3
  ap-southeast-5
  af-south-1
  us-east-1
  us-east-2
  us-west-1
  us-west-2
)

# Override the default region list for testing:
#   LAYER_REGIONS="us-east-1,us-west-2" ./publish-layers.sh ...
if [[ -n "${LAYER_REGIONS:-}" ]]; then
  IFS=',' read -ra REGIONS <<< "${LAYER_REGIONS//[[:space:]]/}"
  echo "=== LAYER_REGIONS override: publishing to ${#REGIONS[@]} region(s): ${REGIONS[*]} ==="
fi

# S3 bucket name prefix — bucket per region is "<prefix>-<region>".
# Override for testing: S3_BUCKET_PREFIX="my-test-bucket-prefix"
S3_BUCKET_PREFIX="${S3_BUCKET_PREFIX:-nr-layers}"

# Public ECR repository alias — override for testing:
#   ECR_REPOSITORY="q6k3q1g1" ./publish-layers.sh build-publish-20-ecr-image
ECR_REPOSITORY="${ECR_REPOSITORY:-x6n7b2o2}"

EXTENSION_DIST_DIR=extensions
EXTENSION_DIST_ZIP=extension.zip
EXTENSION_DIST_PREVIEW_FILE=preview-extensions-ggqizro707

EXTENSION_VERSION=2.8.0

function list_all_regions {
    aws ec2 describe-regions \
      --all-regions \
      --query "Regions[].{Name:RegionName}" \
      --output text | sort
}

function fetch_extension {
    arch=$1

    url="https://github.com/newrelic/newrelic-lambda-extension-rust/releases/download/v${EXTENSION_VERSION}/newrelic-lambda-extension.${arch}.zip"
    rm -rf $EXTENSION_DIST_DIR $EXTENSION_DIST_ZIP
    curl -L $url -o $EXTENSION_DIST_ZIP
}

function download_extension {
    fetch_extension $@

    unzip $EXTENSION_DIST_ZIP -d .
    rm -f $EXTENSION_DIST_ZIP
}

function layer_name_str() {
    rt_part="LambdaExtension"
    arch_part=""
    

    case $1 in
    "java8.al2")
      rt_part="Java8"
      ;;
    "java11")
      rt_part="Java11"
      ;;
    "java17")
      rt_part="Java17"
      ;;
    "java21")
      rt_part="Java21"
      ;;
    "java25")
      rt_part="Java25"
      ;;
    "java")
      rt_part="AgentJava"
      ;;
    "python3.10")
      rt_part="Python310"
      ;;
    "python3.11")
      rt_part="Python311"
      ;;
    "python3.12")
      rt_part="Python312"
      ;;
    "python3.13")
      rt_part="Python313"
      ;;
    "python3.14")
      rt_part="Python314"
      ;;
    "python")
      rt_part="Python"
      ;;
    "nodejs22.x")
      rt_part="NodeJS22X"
      ;;
    "nodejs24.x")
      rt_part="NodeJS24X"
      ;;
    "nodejs26.x")
      rt_part="NodeJS26X"
      ;;
    "nodejs")
      rt_part="NodeJS"
      ;;
    "ruby3.2")
      rt_part="Ruby32"
      ;;
    "ruby3.3")
      rt_part="Ruby33"
      ;;
    "ruby3.4")
      rt_part="Ruby34"
      ;;
    "ruby4.0")
      rt_part="Ruby40"
      ;;
    "dotnet")
      rt_part="Dotnet"
      ;;
    esac

    case $2 in
    "arm64")
      arch_part="ARM64"
      ;;
    "x86_64")
      arch_part=""
      ;;
    esac

    echo "NewRelic${rt_part}${arch_part}"
}

function s3_prefix() {
    name="nr-extension"

    case $1 in
    "java8.al2")
      name="java-8"
      ;;
    "java11")
      name="java-11"
      ;;
    "java")
      name="nr-java-agent"
      ;;
    "python3.10")
      name="nr-python3.10"
      ;;
    "python3.11")
      name="nr-python3.11"
      ;;
    "python3.12")
      name="nr-python3.12"
      ;;
    "python3.13")
      name="nr-python3.13"
      ;;
    "python3.14")
      name="nr-python3.14"
      ;;
    "python")
      name="nr-python"
      ;;
    "nodejs22.x")
      name="nr-nodejs22.x"
      ;;
    "nodejs24.x")
      name="nr-nodejs24.x"
      ;;
    "nodejs26.x")
      name="nr-nodejs26.x"
      ;;
    "nodejs")
      name="nr-nodejs"
      ;;
    "ruby3.3")
      name="nr-ruby3.3"
      ;;
    "ruby3.4")
      name="nr-ruby3.4"
      ;;
    "ruby4.0")
      name="nr-ruby4.0"
      ;;
    "dotnet")
      name="nr-dotnet"
      ;;
    esac

    echo $name
}

function agent_name_str() {
    local runtime=$1
    local agent_name
   
    case $runtime in
        "provided")
            agent_name="provided"
            ;;
        "dotnet")
            agent_name="Dotnet"
            ;;
        "nodejs"|"nodejs22.x"|"nodejs24.x"|"nodejs26.x")
            agent_name="Node"
            ;;
        "ruby3.2"|"ruby3.3"|"ruby3.4"|"ruby4.0")
            agent_name="Ruby"
            ;;
        "java8.al2"|"java11"|"java17"|"java21"|"java25"|"java")
            agent_name="Java"
            ;;
        "python"|"python3.10"|"python3.11"|"python3.12"|"python3.13"|"python3.14")
            agent_name="Python"
            ;;
        *)
            agent_name="none"
            ;;
    esac

    echo $agent_name
}

function hash_file() {
    if command -v md5sum &> /dev/null ; then
        md5sum $1 | awk '{ print $1 }'
    else
        md5 -q $1
    fi
}

function publish_public_layer {
  layer_name=$1
  bucket_name=$2
  s3_key=$3
  description=$4
  arch_flag=$5
  region=$6
  runtime_name=$7
  compat_list=("${@:8}")


  layer_version=$(aws lambda publish-layer-version \
    --layer-name ${layer_name} \
    --content "S3Bucket=${bucket_name},S3Key=${s3_key}" \
    --description "${description}"\
    --license-info "Apache-2.0" $arch_flag \
    --compatible-runtimes ${compat_list[*]} \
    --region "$region" \
    --output text \
    --query Version) || return 1
  echo "Published ${runtime_name} layer version ${layer_version} to ${region}"

  echo "Setting public permissions for ${runtime_name} layer version ${layer_version} in ${region}"
  aws lambda add-layer-version-permission \
    --layer-name ${layer_name} \
    --version-number "$layer_version" \
    --statement-id public \
    --action lambda:GetLayerVersion \
    --principal "*" \
    --region "$region"
  echo "Public permissions set for ${runtime_name} layer version ${layer_version} in region ${region}"

}


function publish_layer {
    layer_archive=$1
    region=$2
    runtime_name=$3
    arch=$4
    newrelic_agent_version=${5:-"none"}
    slim=${6:-""}
    agent_name=$( agent_name_str $runtime_name )
    layer_name=$( layer_name_str $runtime_name $arch )

    hash=$( hash_file $layer_archive | awk '{ print $1 }' )

    bucket_name="${S3_BUCKET_PREFIX}-${region}"
    s3_key="$( s3_prefix $runtime_name )/${hash}.${arch}.zip"

    compat_list=( $runtime_name )
    if [[ $runtime_name == "provided" ]]
    then compat_list=("provided" "provided.al2" "provided.al2023" "dotnetcore3.1")
    fi

    if [[ $runtime_name == "dotnet" ]]
    then compat_list=("dotnet6" "dotnet8" "dotnet10")
    fi

    if [[ $runtime_name == "java" ]]
    then compat_list=("java17" "java21" "java25")
    fi
    
    if [[ $runtime_name == "python" ]]
    then compat_list=("python3.10" "python3.11" "python3.12" "python3.13" "python3.14")
    fi

    if [[ $runtime_name == "nodejs" ]]
    then compat_list=("nodejs22.x" "nodejs24.x" "nodejs26.x")
    fi

    echo "Uploading ${layer_archive} to s3://${bucket_name}/${s3_key}"
    aws --region "$region" s3 cp $layer_archive "s3://${bucket_name}/${s3_key}"

   if [[ ${REGIONS[*]} =~ $region ]];
   then arch_flag="--compatible-architectures $arch"
   else arch_flag=""
   fi

    base_description="New Relic Layer for ${runtime_name} (${arch})"
    extension_info=" with New Relic Extension v${EXTENSION_VERSION}"
    
    if [[ $newrelic_agent_version != "none" ]]; then
        if [[ $agent_name != "provided" ]]; then
            agent_info=" and ${agent_name} agent v${newrelic_agent_version}"
        else
            base_description="New Relic Layer for OS only runtime (${arch})"
            agent_info=""
        fi

        description="${base_description}${extension_info}${agent_info}"
    else
        if [[ $agent_name == "Java" ]]; then
            description="${base_description}${extension_info}"
        else
            description="${base_description}."
        fi
    fi

    echo "Publishing ${runtime_name} layer to ${region}"
    if [[ $slim == "slim" ]]; then
        echo "Publishing ${runtime_name} slim layer to ${region}"
        layer_name="${layer_name}-slim"
        base_description="New Relic slim Layer without opentelemetry for ${runtime_name} (${arch})"
        description="${base_description}${extension_info}${agent_info}"
    fi
    publish_public_layer $layer_name $bucket_name $s3_key "$description" "$arch_flag" "$region" "$runtime_name" "${compat_list[@]}"

}

# Staging region/bucket — overridable via environment for local testing.
STAGING_REGION="${STAGING_REGION:-us-east-1}"

# Publish a single layer zip to the staging account as <LayerName>-staging[-slim].
# Prints the full layer ARN to stdout; all progress messages go to stderr.
# Uses direct zip upload (no S3 hop) so no bucket policy changes are needed.
function publish_staging_layer {
    layer_archive=$1
    runtime_name=$2
    arch=$3
    newrelic_agent_version=${4:-"none"}
    slim=${5:-""}

    layer_name=$( layer_name_str $runtime_name $arch )
    staging_layer_name="${layer_name}-staging"
    if [[ $slim == "slim" ]]; then
        staging_layer_name="${layer_name}-slim-staging"
    fi

    compat_list=( $runtime_name )
    if [[ $runtime_name == "provided" ]]; then compat_list=("provided" "provided.al2" "provided.al2023" "dotnetcore3.1"); fi
    if [[ $runtime_name == "dotnet" ]];   then compat_list=("dotnet6" "dotnet8" "dotnet10"); fi
    if [[ $runtime_name == "python" ]];   then compat_list=("python3.10" "python3.11" "python3.12" "python3.13" "python3.14"); fi
    if [[ $runtime_name == "nodejs" ]];   then compat_list=("nodejs22.x" "nodejs24.x" "nodejs26.x"); fi

    echo "Publishing staging layer ${staging_layer_name} (${arch}) to ${STAGING_REGION}" >&2
    layer_version=$(aws lambda publish-layer-version \
        --layer-name "${staging_layer_name}" \
        --region "${STAGING_REGION}" \
        --zip-file "fileb://${layer_archive}" \
        --compatible-architectures "${arch}" \
        --compatible-runtimes "${compat_list[@]}" \
        --query 'Version' \
        --output text)

    echo "Staged ${staging_layer_name}:${layer_version}" >&2
    account_id=$(aws sts get-caller-identity --query Account --output text)
    partition="aws"
    if [[ "${STAGING_REGION}" == us-gov-* ]]; then
        partition="aws-us-gov"
    fi
    echo "arn:${partition}:lambda:${STAGING_REGION}:${account_id}:layer:${staging_layer_name}:${layer_version}"
}

# Delete a staging layer version (best-effort; never fails the caller).
function delete_staging_layer {
    layer_name=$1
    version=$2
    echo "Deleting staging layer ${layer_name}:${version} in ${STAGING_REGION}"
    aws lambda delete-layer-version \
        --layer-name "${layer_name}" \
        --version-number "${version}" \
        --region "${STAGING_REGION}" 2>/dev/null || true
}


function publish_docker_ecr {
    layer_archive=$1
    runtime_name=$2
    arch=$3
    slim=${4:-""}

    if [[ ${arch} =~ 'arm64' ]];
    then 
        arch_flag="-arm64"
        platform="linux/arm64"
    else 
        arch_flag=""
        platform="linux/amd64"
    fi

    version_flag=$(echo "$runtime_name" | sed 's/[^0-9]//g')
    language_flag=$(echo "$runtime_name" | sed 's/[0-9].*//')

    if [[ ${runtime_name} =~ 'extension' ]]; then
    version_flag=$EXTENSION_VERSION
    language_flag="lambdaextension"
    fi

    if [[ ${runtime_name} =~ 'dotnet' ]]; then
    version_flag=""
    arch_flag=${arch}
    fi

    if [[ ${runtime_name} == 'java' ]]; then
    version_flag=""
    arch_flag=${arch}
    language_flag="java-agent"
    fi  
    if [[ $runtime_name == "python" || $runtime_name == "nodejs" ]]; then
    version_flag=""
    arch_flag=${arch}
    fi

    slim_flag=""
    if [ "$slim" == "slim" ]; then
        slim_flag="-slim"
    fi

    # Remove 'dist/' prefix
    if [[ $layer_archive == dist/* ]]; then
      file_without_dist="${layer_archive#dist/}"
      echo "File without 'dist/': $file_without_dist"
    else
      file_without_dist=$layer_archive
      echo "File does not start with 'dist/': $file_without_dist"
    fi

    # Public ECR repository alias — set ECR_REPOSITORY env var to override
    repository="${ECR_REPOSITORY}"

    # copy dockerfile
    cp ../Dockerfile.ecrImage .

    echo "Running : aws ecr-public get-login-password --region us-east-1 | docker login --username AWS --password-stdin public.ecr.aws/${repository}"
    aws ecr-public get-login-password --region us-east-1 | docker login --username AWS --password-stdin public.ecr.aws/${repository}

    echo "docker buildx build --platform ${platform} -t layer-nr-image-${language_flag}-${version_flag}${arch_flag}${slim}:latest \
    -f Dockerfile.ecrImage \
    --build-arg layer_zip=${layer_archive} \
    --build-arg file_without_dist=${file_without_dist} \
    ."

    docker buildx build --platform ${platform} -t layer-nr-image-${language_flag}-${version_flag}${arch_flag}${slim}:latest \
    -f Dockerfile.ecrImage \
    --build-arg layer_zip=${layer_archive} \
    --build-arg file_without_dist=${file_without_dist} \
    .

    echo "docker tag layer-nr-image-${language_flag}-${version_flag}${arch_flag}${slim}:latest public.ecr.aws/${repository}/newrelic-lambda-layers-${language_flag}${slim_flag}:${version_flag}${arch_flag}"
    docker tag layer-nr-image-${language_flag}-${version_flag}${arch_flag}${slim}:latest public.ecr.aws/${repository}/newrelic-lambda-layers-${language_flag}${slim_flag}:${version_flag}${arch_flag}
    echo "docker push public.ecr.aws/${repository}/newrelic-lambda-layers-${language_flag}${slim_flag}:${version_flag}${arch_flag}"
    docker push public.ecr.aws/${repository}/newrelic-lambda-layers-${language_flag}${slim_flag}:${version_flag}${arch_flag}

    # delete dockerfile
    rm -rf Dockerfile.ecrImage
}

function publish_docker_hub {
  layer_archive=$1
  runtime_name=$2
  arch=$3
  if [[ ${arch} =~ 'arm64' ]];
  then arch_flag="-arm64"
  else arch_flag=""
  fi
  version_flag=$(echo "$runtime_name" | sed 's/[^0-9]//g')
  language_flag=$(echo "$runtime_name" | sed 's/[0-9].*//')
  # Remove 'dist/' prefix
  if [[ $layer_archive == dist/* ]]; then
    file_without_dist="${layer_archive#dist/}"
    echo "File without 'dist/': $file_without_dist"
  else
    file_without_dist=$layer_archive
    echo "File does not start with 'dist/': $file_without_dist"
  fi

  # copy dockerfile
  cp ../Dockerfile.ecrImage .
  echo "docker build -t ${language_flag}-${version_flag}${arch_flag}:latest \
  -f Dockerfile.ecrImage \
  --build-arg layer_zip=${layer_archive} \
  --build-arg file_without_dist=${file_without_dist} \
  ."
  docker build -t ${language_flag}-${version_flag}${arch_flag}:latest \
  -f Dockerfile.ecrImage \
  --build-arg layer_zip=${layer_archive} \
  --build-arg file_without_dist=${file_without_dist} \
  .
  echo "docker tag ${language_flag}-${version_flag}${arch_flag}:latest newrelic/newrelic-lambda-layers:${language_flag}-${version_flag}${arch_flag}"
  docker tag ${language_flag}-${version_flag}${arch_flag}:latest newrelic/newrelic-lambda-layers:${language_flag}-${version_flag}${arch_flag}
  echo "docker push newrelic/newrelic-lambda-layers:${language_flag}-${version_flag}${arch_flag}"
  docker push newrelic/newrelic-lambda-layers:${language_flag}-${version_flag}${arch_flag}
}

# Calls publish_layer for one region; prints [OK]/[FAIL] and returns 0/1.
# Args: <zip> <region> <runtime> <arch> [version] [slim]
publish_layer_safe() {
  local region="${2}"
  if publish_layer "$@"; then
    echo "  [OK]  ${region}"
    return 0
  else
    echo "  [FAIL] ${region} — skipped (see AWS error above)"
    return 1
  fi
}

# Iterates REGIONS[@], calling publish_layer_safe per region.
# Writes a table to $GITHUB_STEP_SUMMARY and failure_summary to $GITHUB_OUTPUT.
# Exits 1 (after all regions are attempted) if any region failed.
# Usage: run_region_loop <zip> <runtime> <arch> [version] [slim]
run_region_loop() {
  local zip=$1
  shift
  local extra_args=("$@")
  local -a failed=() passed=()

  # If PUBLISH_REGIONS is set, restrict to that comma-separated list of regions.
  # Used by workflow_dispatch re-runs to retry only specific failed regions.
  local -a target_regions=("${REGIONS[@]}")
  if [[ -n "${PUBLISH_REGIONS:-}" ]]; then
    local -a filter
    IFS=',' read -ra filter <<< "${PUBLISH_REGIONS//[[:space:]]/}"
    target_regions=()
    for r in "${REGIONS[@]}"; do
      for f in "${filter[@]}"; do
        [[ "$r" == "$f" ]] && { target_regions+=("$r"); break; }
      done
    done
    echo "=== Region filter active: targeting ${#target_regions[@]}/${#REGIONS[@]} region(s): ${target_regions[*]:-none} ==="
  fi

  for region in "${target_regions[@]}"; do
    if publish_layer_safe "$zip" "$region" "${extra_args[@]}"; then
      passed+=("$region")
    else
      failed+=("$region")
    fi
  done

  local total=$(( ${#passed[@]} + ${#failed[@]} ))
  local label="${extra_args[0]:-layer} ${extra_args[1]:-}"

  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
      printf "### Region Publish: %s\n" "$label"
      printf "| Region | Status |\n|--------|--------|\n"
      for r in "${passed[@]}"; do printf "| \`%s\` | ✅ passed |\n" "$r"; done
      for r in "${failed[@]}"; do printf "| \`%s\` | ❌ FAILED |\n" "$r"; done
    } >> "$GITHUB_STEP_SUMMARY" 2>/dev/null || true
  fi

  if [[ ${#failed[@]} -gt 0 ]]; then
    local summary="${#failed[@]}/${total} regions failed: ${failed[*]}"
    # Non-Docker steps: write directly to GITHUB_OUTPUT
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
      echo "failure_summary=${summary}" >> "$GITHUB_OUTPUT" 2>/dev/null || true
    fi
    # Docker steps: write to FAILED_REGIONS_FILE; host runner relays to GITHUB_OUTPUT
    if [[ -n "${FAILED_REGIONS_FILE:-}" ]]; then
      echo "failure_summary=${summary}" >> "${FAILED_REGIONS_FILE}" 2>/dev/null || true
    fi
  fi

  echo ""
  echo "=== Region Publish Summary: ${label} ==="
  echo "  Passed (${#passed[@]}/${total}): ${passed[*]:-none}"
  echo "  Failed (${#failed[@]}/${total}): ${failed[*]:-none}"

  if [[ ${#failed[@]} -gt 0 ]]; then
    echo "ERROR: ${#failed[@]}/${total} region(s) failed"
    return 1
  fi
}

# Global accumulators for ECR publish results within one script invocation.
declare -ga _ECR_PASSED=()
declare -ga _ECR_FAILED=()

# Calls publish_docker_ecr; accumulates pass/fail into _ECR_PASSED/_ECR_FAILED.
# Never propagates failure — call finalize_ecr_results at the end instead.
# Args: same as publish_docker_ecr (<zip> <runtime> <arch> [slim])
publish_ecr_safe() {
  local label="${2}-${3}${4:+-$4}"
  if publish_docker_ecr "$@"; then
    echo "  [ECR OK]   ${label}"
    _ECR_PASSED+=("$label")
  else
    echo "  [ECR FAIL] ${label} — see Docker/AWS error above"
    _ECR_FAILED+=("$label")
  fi
  return 0
}

# Writes ECR summary table to $GITHUB_STEP_SUMMARY and ecr_failure_summary to
# $GITHUB_OUTPUT, then returns 1 if any images failed.
# Call once after all publish_ecr_safe calls for a given publish block.
# Args: [label] — optional human label for the summary heading
finalize_ecr_results() {
  local label="${1:-ECR}"
  local total=$(( ${#_ECR_PASSED[@]} + ${#_ECR_FAILED[@]} ))

  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
      printf "### ECR Image Publish: %s\n" "$label"
      printf "| Image | Status |\n|-------|--------|\n"
      for i in "${_ECR_PASSED[@]}"; do printf "| \`%s\` | ✅ passed |\n" "$i"; done
      for i in "${_ECR_FAILED[@]}"; do printf "| \`%s\` | ❌ FAILED |\n" "$i"; done
    } >> "$GITHUB_STEP_SUMMARY" 2>/dev/null || true
  fi

  echo ""
  echo "=== ECR Publish Summary: ${label} ==="
  echo "  Passed (${#_ECR_PASSED[@]}/${total}): ${_ECR_PASSED[*]:-none}"
  echo "  Failed (${#_ECR_FAILED[@]}/${total}): ${_ECR_FAILED[*]:-none}"

  if [[ ${#_ECR_FAILED[@]} -gt 0 ]]; then
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
      echo "ecr_failure_summary=${#_ECR_FAILED[@]}/${total} ECR images failed: ${_ECR_FAILED[*]}" \
        >> "$GITHUB_OUTPUT" 2>/dev/null || true
    fi
    echo "ERROR: ${#_ECR_FAILED[@]}/${total} ECR image(s) failed"
    return 1
  fi
  return 0
}
