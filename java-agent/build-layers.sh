#!/bin/bash

set -Eeuo pipefail

AGENT_PATH=${1:-""}

export KEEP_PREFIX="aws-lambda-java-core"
export AGENT_JAR=newrelic.jar
export AGENT_JAR_STRIPPED=newrelic-stripped.jar

export AGENT_DIR=newrelic
export DIST_DIR=dist
export EXEC_WRAPPER=newrelic-java-handler
export LIB_HANDLER=lib-handler.sh
export AGENT_VERSION_FILE=java-agent-version.txt

export JAVA_AGENT_DIST_X86_64=$DIST_DIR/java-agent.x86_64.zip
export JAVA_AGENT_DIST_ARM64=$DIST_DIR/java-agent.arm64.zip

export JAVA_AGENT_SLIM_DIST_X86_64=$DIST_DIR/java-agent-slim.x86_64.zip
export JAVA_AGENT_SLIM_DIST_ARM64=$DIST_DIR/java-agent-slim.arm64.zip

source ../libBuild.sh
source versions.sh

function build-java-agent {
    distribution_file=$1
    arch=$2
    java_handler_path=$3
    agent_path=${4:-""}
    is_slim=${5:-""}
    echo "Building New Relic layer for the Java Agent ($arch)"
    rm -rf $AGENT_DIR "$distribution_file"
    mkdir -p $DIST_DIR
    get_agent "$agent_path" "$is_slim"
    download_extension "$arch"
    cp "$java_handler_path" ./$EXEC_WRAPPER
    zip -rq "$distribution_file" "$EXTENSION_DIST_DIR" "$EXTENSION_DIST_PREVIEW_FILE" ./$EXEC_WRAPPER $AGENT_DIR $LIB_HANDLER
    rm -rf $AGENT_DIR "$EXTENSION_DIST_DIR" "$EXTENSION_DIST_PREVIEW_FILE" ./$EXEC_WRAPPER
    echo "Build complete: ${distribution_file}"
}

function get_agent {
    agent_path=${1:-""}
    is_slim=${2:-""}
    rm -rf $AGENT_JAR

    if [[ -n "$agent_path" ]]; then
        echo "Copying agent from $agent_path"
        cp ${agent_path} $AGENT_JAR
    else
         url="https://download.newrelic.com/newrelic/java-agent/newrelic-agent/${NEWRELIC_AGENT_VERSION}/newrelic-agent-${NEWRELIC_AGENT_VERSION}.jar"
         echo "Downloading agent from $url"
         curl -L $url -o $AGENT_JAR
    fi

    if [[ "$is_slim" == "true" ]]; then
        strip_jar $AGENT_JAR
        if [[ -f "$AGENT_JAR_STRIPPED" ]]; then
            rm -f $AGENT_JAR
            mv $AGENT_JAR_STRIPPED $AGENT_JAR
        fi 
        
    fi

    mkdir -p $AGENT_DIR
    mv $AGENT_JAR $AGENT_DIR/$AGENT_JAR
    echo "$NEWRELIC_AGENT_VERSION" > $AGENT_DIR/$AGENT_VERSION_FILE
    rm -f $AGENT_JAR
}


function strip_jar {
    source_jar=${1:-""}
    if [[ ! -f "$source_jar" ]]; then
        echo "Jar not found: $source_jar. Build it first with ./gradlew jar" >&2
        return
    fi

    target_jar="${2:-${source_jar%.jar}-stripped.jar}"
    if [[ "$target_jar" -ef "$source_jar" ]]; then
        echo "Output jar must differ from the input jar: $source_jar" >&2
        return
    fi
    cp "$source_jar" "$target_jar"

    entries=()
    while IFS= read -r entry; do
        entries+=("$entry")
    done < <(unzip -Z1 "$target_jar" | grep -E '^instrumentation/[^/]+\.jar$' | grep -v "^instrumentation/${KEEP_PREFIX}" || true)

    if [[ ${#entries[@]} -eq 0 ]]; then
        echo "No instrumentation jars to remove from $target_jar"
        return
    fi

    # Delete in batches to stay under the argument length limit
    printf '%s\n' "${entries[@]}" | xargs -n 200 zip -q -d "$target_jar"

    remaining=$(unzip -Z1 "$target_jar" | grep -cE '^instrumentation/[^/]+\.jar$' || true)
    echo "Removed ${#entries[@]} instrumentation jars from $target_jar; $remaining kept:"
    unzip -Z1 "$target_jar" | grep -E '^instrumentation/[^/]+\.jar$'

}

build-java-agent $JAVA_AGENT_DIST_X86_64 x86_64 ./java-handler-full "$AGENT_PATH" "false"
build-java-agent $JAVA_AGENT_DIST_ARM64 arm64 ./java-handler-full "$AGENT_PATH" "false"
build-java-agent $JAVA_AGENT_SLIM_DIST_X86_64 x86_64 ./java-handler-slim "$AGENT_PATH" "true"
build-java-agent $JAVA_AGENT_SLIM_DIST_ARM64 arm64 ./java-handler-slim "$AGENT_PATH" "true"