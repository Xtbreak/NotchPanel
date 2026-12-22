#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BACKEND_GATE_REF=""
TEST_FILTER=""
SKIP_TESTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --backend-gate)
      BACKEND_GATE_REF="${2:-}"
      shift 2
      ;;
    --filter)
      TEST_FILTER="${2:-}"
      shift 2
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 2
      ;;
  esac
done

echo "==> [1/4] 静态红线扫描"

# 1. 禁止 WebKit / WebView
if grep -rnE '(^|[^[:alnum:]_])(import[[:space:]]+WebKit|WKWebView)([^[:alnum:]_]|$)' Sources/ Tests/ 2>/dev/null; then
  echo "FAIL: 检测到禁止的 WebKit / WKWebView 引用" >&2
  exit 1
fi

# 2. 禁止启用语音处理自动闪避
if grep -rnE 'setVoiceProcessingEnabled\([[:space:]]*true[[:space:]]*\)' Sources/ 2>/dev/null; then
  echo "FAIL: 检测到禁止的 setVoiceProcessingEnabled(true)" >&2
  exit 1
fi

# 3. 编译期边界二次静态校验
if grep -rnE '^[[:space:]]*import[[:space:]]+NotchPanelBackend\b' Sources/NotchPanelUI/ 2>/dev/null; then
  echo "FAIL: NotchPanelUI 禁止 import NotchPanelBackend" >&2
  exit 1
fi

if grep -rnE '^[[:space:]]*import[[:space:]]+NotchPanelUI\b' Sources/NotchPanelBackend/ 2>/dev/null; then
  echo "FAIL: NotchPanelBackend 禁止 import NotchPanelUI" >&2
  exit 1
fi

# 4. 疑似明文 API 密钥日志输出拦截
if grep -rnE '(print|NSLog|os_log|logger\.(debug|info|notice|warning|error|fault))\([^\n]*(apiKey|api_key|secretKey|Authorization:[[:space:]]*Bearer)' Sources/ 2>/dev/null; then
  echo "FAIL: 检测到疑似在日志中输出 API 密钥" >&2
  exit 1
fi

# 5. 单文件行数红线（超过 450 行硬拦截）
OVERSIZED=0
while IFS= read -r file; do
  [[ -z "$file" ]] && continue
  lines=$(wc -l < "$file" | tr -d ' ')
  if (( lines > 450 )); then
    echo "FAIL: $file 共 $lines 行，超过 450 行单文件红线，请按职责拆分" >&2
    OVERSIZED=1
  fi
done < <(find Sources/ -name "*.swift" -type f 2>/dev/null | sort)
if (( OVERSIZED != 0 )); then
  exit 1
fi

echo "==> [2/4] 边界改动校验"
if [[ -n "$BACKEND_GATE_REF" ]]; then
  CHANGED_FILES=$(git diff --name-only "$BACKEND_GATE_REF"...HEAD; git diff --name-only; git ls-files --others --exclude-standard)
  if echo "$CHANGED_FILES" | grep -E '^Sources/NotchPanelUI/' >/dev/null 2>&1; then
    echo "FAIL: 后端任务包严禁改动 Sources/NotchPanelUI/:" >&2
    echo "$CHANGED_FILES" | grep -E '^Sources/NotchPanelUI/' >&2
    exit 1
  fi
  if echo "$CHANGED_FILES" | grep -E '^Sources/NotchPanelCore/' >/dev/null 2>&1; then
    echo "FAIL: 后端任务包未经批准禁止改动 Sources/NotchPanelCore/:" >&2
    echo "$CHANGED_FILES" | grep -E '^Sources/NotchPanelCore/' >&2
    exit 1
  fi
  echo "OK: 后端边界校验通过（基线 ${BACKEND_GATE_REF}）"
else
  echo "SKIP: 未指定 --backend-gate"
fi

echo "==> [3/4] Swift 编译检查"
swift build

if (( SKIP_TESTS == 0 )); then
  echo "==> [4/4] 执行单元测试"
  if [[ -n "$TEST_FILTER" ]]; then
    swift test --filter "$TEST_FILTER"
  else
    swift test
  fi
else
  echo "==> [4/4] 已跳过测试 (--skip-tests)"
fi

echo "PASS: 所有门禁检查通过"
