#!/bin/sh
# 被各验证脚本 source；宿主架构决定模拟器切片，真机始终使用 iosArm64。
SIMULATOR_ARCH="$(uname -m)"
case "$SIMULATOR_ARCH" in
  arm64)
    KOTLIN_HOST_TARGET=macosArm64
    KOTLIN_HOST_TASK=MacosArm64
    KOTLIN_SIM_TARGET=iosSimulatorArm64
    KOTLIN_SIM_TASK=IosSimulatorArm64
    ;;
  x86_64)
    KOTLIN_HOST_TARGET=macosX64
    KOTLIN_HOST_TASK=MacosX64
    KOTLIN_SIM_TARGET=iosX64
    KOTLIN_SIM_TASK=IosX64
    ;;
  *) echo "Unsupported Apple runner architecture: $SIMULATOR_ARCH" >&2; return 1 ;;
esac
export SIMULATOR_ARCH KOTLIN_HOST_TARGET KOTLIN_HOST_TASK KOTLIN_SIM_TARGET KOTLIN_SIM_TASK
