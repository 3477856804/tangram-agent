#!/usr/bin/env bash
#
# 檀阁瑞木 Tangram —— 前端构建脚本
#
# 封装: cd frontend && flutter pub get && flutter build <platform>
#   platform: linux / windows / macos / android / ios（参数指定）
#
# 说明：桌面端（linux / windows / macos）为优先支持目标；移动端 android 次之；
#       iOS 受 App Store 发版约束；
#       Web 端 FFI 不适用，不纳入核心承诺。
#
# 用法：
#   scripts/build_frontend.sh <platform> [--extra "args"] [-h|--help]
#
# 约定：set -euo pipefail；不写死密钥/令牌；做参数/存在性检查。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
FRONTEND_DIR="${REPO_ROOT}/frontend"

# 版本真源统一：仓库根 VERSION 是唯一真源（harness/version.py 的
# assert_version_frozen 会校验 pubspec / 后端包 / App 常量全部等于它）。
# 优先级：显式 TGA_VER（CI 发版时注入）> VERSION > 0.0.1。
# 旧实现会去 GitHub 产物仓库查「最新 Release +1」，本地构建因此把 pubspec
# 写成 0.0.11 而 VERSION 仍是 0.0.4，直接把版本一致性校验打红——这是一处
# 真实的「构建反向污染源码」缺陷，已移除远端查询。
TGA_VERSION="${TGA_VER:-}"
if [[ -z "${TGA_VERSION}" ]]; then
  TGA_VERSION="$(tr -d '[:space:]' < "${REPO_ROOT}/VERSION" 2>/dev/null || true)"
fi
[[ -n "${TGA_VERSION}" ]] || TGA_VERSION="0.0.1"
python3 -c "
import re, sys
p, ver = sys.argv[1], sys.argv[2]
s = open(p, encoding='utf-8').read()
s2 = re.sub(r'(?m)^version:\s*\S+', 'version: ' + ver + '+1', s, count=1)
if s2 != s:
    open(p, 'w', encoding='utf-8', newline='').write(s2)
" "${FRONTEND_DIR}/pubspec.yaml" "${TGA_VERSION}"
echo "==> OTA 版本真源: TANGRAM_VERSION=${TGA_VERSION}（VERSION 单一真源 + pubspec 同步）"

EXTRA_ARGS=()

# 桌面端优先：未指定平台时提示
if [[ $# -lt 1 ]]; then
  echo "用法: $0 <platform>  (linux|windows|macos|android|ios)" >&2
  echo "说明: 桌面端(linux/windows/macos)为优先支持目标。" >&2
  exit 1
fi

PLATFORM="$1"; shift

case "${PLATFORM}" in
  linux|windows|macos|android|ios) ;;
  *)
    echo "错误: 不支持的平台 '${PLATFORM}'" >&2
    echo "支持: linux windows macos android ios" >&2
    exit 1
    ;;
esac

while [[ $# -gt 0 ]]; do
  case "$1" in
    --extra) EXTRA_ARGS+=($2); shift 2 ;;
    -h|--help)
      echo "用法: $0 <platform> [--extra 'args']"
      exit 0
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

if [[ ! -d "${FRONTEND_DIR}" ]]; then
  echo "错误: 未找到前端目录 ${FRONTEND_DIR}" >&2
  exit 1
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "错误: 未找到 flutter 命令。请先安装 Flutter SDK。" >&2
  exit 1
fi

echo "==> 前端构建: 平台=${PLATFORM} (桌面端优先)"

if [[ "${PLATFORM}" == "windows" || "${PLATFORM}" == "linux" ]]; then
  python3 "${SCRIPT_DIR}/prepare_desktop_runtime.py" "${PLATFORM}"
fi

# Flutter 项目默认不携带各平台运行器；首次构建时在临时目录生成后只拷贝平台目录，
# 避免 flutter create 覆盖现有 pubspec / 测试文件。
if [[ ! -d "${FRONTEND_DIR}/${PLATFORM}" ]]; then
  echo "==> 未发现 ${PLATFORM} 运行器，生成平台模板并拷贝"
  TMP_PLATFORM_DIR="$(mktemp -d)"
  ( cd "${TMP_PLATFORM_DIR}" && flutter create --platforms="${PLATFORM}" --project-name tangram . >/dev/null )
  cp -a "${TMP_PLATFORM_DIR}/${PLATFORM}" "${FRONTEND_DIR}/"
  rm -rf "${TMP_PLATFORM_DIR}"
fi

# Linux：注入 C++ 异常展开修复。Flutter 3.50 引擎导出 libunwind 的 _Unwind_*
# 符号，会抢走异常展开，使 flutter_secure_storage_linux 在无 Secret Service
# 的机器上抛出的 LibsecretError 无法被 catch 而直接 terminate（应用启动即崩）。
# 让 libgcc_s 的 unwinder 优先，恢复插件自身的 catch 路径。幂等、仅 linux 生效。
if [[ "${PLATFORM}" == "linux" ]]; then
  bash "${SCRIPT_DIR}/inject_linux_unwind_fix.sh"
fi

# Android：平台运行器目录不入库、由 flutter create 生成，因此「所有文件访问」
# 权限声明与原生授权通道必须在每次生成后幂等注入，保证任意机器重建的 APK
# 都具备设备文件访问能力。脚本对非 android 平台不执行，幂等可重复运行。
# 品牌资产：鹿 PNG 已入库，构建前校验其与真源 SVG 一致（不引入渲染库依赖）。
# 校验需要 Pillow（读 PNG 模式/尺寸/像素）。缺 Pillow 时明确降级并给出安装
# 命令，而不是抛 ModuleNotFoundError 把构建卡死在一个与代码无关的依赖上。
echo "==> 校验品牌鹿资产（真源派生、透明 PNG 齐备）"
if python3 -c "import PIL" >/dev/null 2>&1; then
  python3 "${SCRIPT_DIR}/gen_brand_assets.py" --check
else
  echo "  [WARN] 当前 python3 缺少 Pillow，跳过品牌资产校验（不阻塞构建）。"
  echo "         需要完整校验请先安装：python3 -m pip install pillow"
fi

# 扩散库（stable-diffusion.cpp）：生成图片在内置沙箱/本地 FFI 中完成。
# 该库以 git submodule 固定源码，需 NDK/CMake 真实编译后随 APK/桌面包分发。
# BUILD_SDCPP=1 显式开启；未开启或缺少前置条件时给出清晰 SKIP，不伪造产物。
build_sdcpp() {
  local sd_src="${REPO_ROOT}/third_party/stable-diffusion.cpp/CMakeLists.txt"
  if [[ ! -f "${sd_src}" ]]; then
    echo "  [SKIP] 扩散库子模块未初始化；如需内置生图请执行："
    echo "         git submodule update --init --recursive third_party/stable-diffusion.cpp"
    return 0
  fi
  if [[ "${PLATFORM}" == "android" ]]; then
    if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
      echo "  [SKIP] 未设置 ANDROID_NDK_HOME；Android 扩散库未编译，生图 FFI 不可用。"
      return 0
    fi
    echo "==> 编译 Android 扩散库并写入 jniLibs"
    ( cd "${FRONTEND_DIR}" && ANDROID_NDK_HOME="${ANDROID_NDK_HOME}" \
        bash scripts/build_sdcpp_android.sh )
  else
    if ! command -v cmake >/dev/null 2>&1; then
      echo "  [SKIP] 未找到 cmake；桌面扩散库未编译。"
      return 0
    fi
    echo "==> 编译桌面扩散库"
    ( cd "${FRONTEND_DIR}" && bash scripts/build_sdcpp_desktop.sh )
  fi
}
if [[ "${BUILD_SDCPP:-0}" == "1" ]]; then
  build_sdcpp
else
  echo "  [SKIP] 扩散库默认不随包编译（BUILD_SDCPP=0）。设置 BUILD_SDCPP=1 开启内置生图。"
fi

if [[ "${PLATFORM}" == "android" ]]; then
  python3 "${FRONTEND_DIR}/android/scripts/bump_version.py" --set "${TGA_VERSION}"
  # Flutter 增量构建会复用旧的 Dart kernel 与 asset bundle，出现过「源码已改、
  # 装到手机上仍是旧界面（旧方块 logo）」的情况。Android 打包一律先清缓存，
  # 保证 kernel_blob.bin / flutter_assets 全部按当前源码重新生成。
  echo "==> 全新构建：清理 Flutter 增量缓存与旧 APK 产物"
  ( cd "${FRONTEND_DIR}" && flutter clean )
  rm -f "${FRONTEND_DIR}"/build/app/outputs/flutter-apk/*.apk \
        "${FRONTEND_DIR}"/android/app/build/outputs/flutter-apk/*.apk \
        "${FRONTEND_DIR}"/build/app/outputs/apk/*/*.apk \
        "${FRONTEND_DIR}"/android/app/build/outputs/apk/*/*.apk \
        "${REPO_ROOT}"/tangram-agent.apk
  echo "==> 注入 Android 设备文件访问能力（幂等）"
  python3 "${SCRIPT_DIR}/inject_android_permissions.py" "${FRONTEND_DIR}/android"
  echo "==> 注入 TGA 品牌（应用名 + 纯鹿启动图标，幂等）"
  python3 "${SCRIPT_DIR}/inject_android_branding.py" "${FRONTEND_DIR}/android"
  echo "==> 注入国内可达构建镜像（Gradle 发行包 + Maven 仓库，幂等）"
  python3 "${SCRIPT_DIR}/inject_android_mirrors.py" "${FRONTEND_DIR}/android"
  echo "==> 统一 Android compileSdk（app 固定 36 + 插件子模块强制 36，幂等）"
  python3 "${SCRIPT_DIR}/inject_android_compile_sdk.py" "${FRONTEND_DIR}/android"
fi

# 国内可达镜像：pub 包与 Flutter 引擎制品（海外环境自动回退官方源也可）
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

# Android：Flutter 工具固定到 <flutter 项目>/build/app/outputs/flutter-apk 找 APK，
# 但部分 AGP / Flutter Gradle Plugin 组合会把产物留在 android/app/build/outputs，
# 于是 flutter 命令以 "failed to produce an .apk file" 退出，而 APK 其实已生成。
# 这里以「实际产物是否存在且为本次新生成」为准，并把 APK 统一交付到仓库根目录，
# 保证任意机器 clone 后一次 build_frontend.sh android 都能拿到可安装的 APK。
if [[ "${PLATFORM}" == "android" ]]; then
  if [[ ${#EXTRA_ARGS[@]} -eq 0 ]]; then EXTRA_ARGS=(--debug); fi
  ( cd "${FRONTEND_DIR}" && flutter pub get ) || { echo "错误: flutter pub get 失败" >&2; exit 1; }
  EXTRA_ARGS+=(--dart-define=TANGRAM_VERSION="${TGA_VERSION}")
  set +e
  ( cd "${FRONTEND_DIR}" && flutter build apk "${EXTRA_ARGS[@]}" )
  BUILD_RC=$?
  set -e
  APK=""
  for f in "${FRONTEND_DIR}"/build/app/outputs/flutter-apk/*.apk \
           "${FRONTEND_DIR}"/android/app/build/outputs/flutter-apk/*.apk \
           "${FRONTEND_DIR}"/build/app/outputs/apk/*/*.apk \
           "${FRONTEND_DIR}"/android/app/build/outputs/apk/*/*.apk; do
    if [[ -f "$f" ]]; then APK="$f"; break; fi
  done
  if [[ -z "$APK" ]] || ! find "$APK" -mmin -60 | grep -q .; then
    echo "错误: 未找到本次构建生成的 APK（flutter build apk 退出码 ${BUILD_RC}）" >&2
    exit 1
  fi
  # 发布防呆：release 产物必须先通过 apksigner 签名校验与 zipalign 对齐校验，
  # 未签名/签名损坏的包绝不能复制成交付物（此前线上出现过「没有签名文件」）。
  IS_RELEASE=0
  for a in "${EXTRA_ARGS[@]}"; do
    [[ "$a" == "--release" ]] && IS_RELEASE=1
  done
  if [[ "$IS_RELEASE" -eq 1 ]]; then
    AH="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
    BT=""
    if [[ -n "$AH" ]]; then
      BT="$(ls -d "$AH"/build-tools/*/ 2>/dev/null | sort -V | tail -1)"
    fi
    APKSIGNER=""
    [[ -n "$BT" && -x "${BT}apksigner" ]] && APKSIGNER="${BT}apksigner"
    [[ -z "$APKSIGNER" ]] && APKSIGNER="$(command -v apksigner 2>/dev/null || true)"
    if [[ -z "$APKSIGNER" ]]; then
      echo "错误: 找不到 apksigner，无法确认 release APK 已签名，拒绝交付" >&2
      exit 1
    fi
    SIG="$("$APKSIGNER" verify --verbose --print-certs "$APK" 2>&1)" || {
      echo "错误: release APK 未通过签名校验（未签名或签名损坏），拒绝交付" >&2
      echo "$SIG" >&2
      exit 1
    }
    # 此处只校验 AGP 产出的 v2+v3；侧载安装器需要的 v1(JAR) 由 CI 交付环节
    # (build-all.yml / build-apk.yml) 用 apksigner 显式三签重签补齐并强校验。
    # AGP 9 的 enableV1Signing 是 no-op，本地脚本无法补 v1，不要在这里强制。
    for scheme in \
      "v2 scheme (APK Signature Scheme v2): true" \
      "v3 scheme (APK Signature Scheme v3): true"; do
      if ! grep -qF "$scheme" <<<"$SIG"; then
        echo "错误: release APK 缺少 $scheme，拒绝交付" >&2
        echo "$SIG" >&2
        exit 1
      fi
    done
    if [[ -n "$BT" && -x "${BT}zipalign" ]]; then
      if ! "${BT}zipalign" -c -v 4 "$APK" >/dev/null; then
        echo "错误: release APK 未通过 zipalign 对齐校验，拒绝交付" >&2
        exit 1
      fi
    fi
    echo "==> release APK 签名与对齐校验通过"
  fi
  cp -f "$APK" "${REPO_ROOT}/tangram-agent.apk"
  mkdir -p "${REPO_ROOT}/dist"
  cp -f "$APK" "${REPO_ROOT}/dist/tangram-agent-${TGA_VERSION}-android.apk"
  echo "==> APK 已产出: ${REPO_ROOT}/tangram-agent.apk"
  echo "    版本化副本: ${REPO_ROOT}/dist/tangram-agent-${TGA_VERSION}-android.apk"
  echo "    源产物: ${APK}"
else
  EXTRA_ARGS+=(--dart-define=TANGRAM_VERSION="${TGA_VERSION}")
  ( cd "${FRONTEND_DIR}" && flutter pub get && flutter build "${PLATFORM}" "${EXTRA_ARGS[@]}" )
  if [[ "${PLATFORM}" == "windows" ]]; then
    # Windows 全量便携包：Release 目录全部内容 + 排除 Windows 无法加载的 ELF 库。
    # 打包只做「排除」，不删除磁盘产物，便于本地直接调试。
    echo "==> 打包 Windows 全量便携包"
    python3 "${SCRIPT_DIR}/pack_windows.py" \
      "${FRONTEND_DIR}/build/windows/x64/runner/Release" \
      "${REPO_ROOT}/dist/tangram-agent-${TGA_VERSION}-windows-x64.zip"
  fi
fi
echo "前端构建完成: ${PLATFORM}"
