#!/bin/bash
# MoA Review Pipeline — novel2hermes
# Usage:
#   ./scripts/moa-review.sh 1                  # Review Chapter 1 (4 perspectives + aggregate)
#   ./scripts/moa-review.sh 1 logic            # Single perspective only
#   ./scripts/moa-review.sh 1-3                # Review chapters 1 through 3
#   ./scripts/moa-review.sh all                # Review all chapters (1-5)
#   ./scripts/moa-review.sh --headless 1       # Use running server at OPENCODE_SERVER_URL
#
# Headless mode requires opencode serve running in another terminal:
#   opencode serve --port 4096
# Or use: make server-start
#
# Environment:
#   OPENCODE_SERVER_URL   Server URL (default: http://127.0.0.1:4096)

set -euo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null || echo "$(dirname "$0")/..")"

# ---- Parse args ----
HEADLESS=false
ARGS=()

for arg in "$@"; do
  case "$arg" in
    --headless) HEADLESS=true ;;
    --*) echo "Unknown option: $arg"; exit 1 ;;
    *) ARGS+=("$arg") ;;
  esac
done

CHAPTER="${ARGS[0]:-}"
PERSPECTIVE="${ARGS[1]:-all}"
TIMESTAMP=$(date '+%Y%m%d-%H%M%S')
RESULTS_DIR="results"
mkdir -p "$RESULTS_DIR"

# ---- OpenCode run command ----
OPENCODE_SERVER_URL="${OPENCODE_SERVER_URL:-http://127.0.0.1:4096}"

if [[ "$HEADLESS" == true ]]; then
  OPENCODE_CMD=(opencode run "--attach=$OPENCODE_SERVER_URL")
  echo "🔗 Headless mode — attaching to $OPENCODE_SERVER_URL"
else
  OPENCODE_CMD=(opencode run)
fi

# ---- Help ----
if [[ "$CHAPTER" == "" || "$CHAPTER" == "help" || "$CHAPTER" == "--help" ]]; then
  sed -n '2,14p' "$0"
  exit 0
fi

# ---- Resolve chapters ----
if [[ "$CHAPTER" == "all" ]]; then
  CHAPTERS=(1 2 3 4 5)
elif [[ "$CHAPTER" == *-* ]]; then
  START=$(echo "$CHAPTER" | cut -d- -f1)
  END=$(echo "$CHAPTER" | cut -d- -f2)
  CHAPTERS=($(seq "$START" "$END"))
else
  CHAPTERS=("$CHAPTER")
fi

# ---- Perspective labels ----
PERSPECTIVE_LABELS() {
  case "$1" in
    logic)       echo "論理整合性 (Logical Consistency)" ;;
    style)       echo "文体・表現技法 (Style/Technique)" ;;
    authenticity) echo "時代考証 (Period Authenticity)" ;;
    reader)      echo "読者視点 (Reader Perspective)" ;;
    all)         echo "4視点統合 (All Perspectives)" ;;
    aggregate)   echo "合議集約 (Aggregated)" ;;
  esac
}

# ---- Run single review ----
run_review() {
  local ch="$1"
  local perspective="$2"
  local jp_file="novel/第${ch}章.md"
  local en_file="novel/en/Chapter${ch}.md"
  local output_file="${RESULTS_DIR}/review-ch${ch}-${perspective}-${TIMESTAMP}.md"

  echo "━━━ Reviewing Chapter ${ch}: $(PERSPECTIVE_LABELS "$perspective") ━━━"

  if [[ ! -f "$jp_file" ]]; then
    echo "⚠️  $jp_file not found, skipping"
    return
  fi

  # Build prompt file
  local prompt_file="/tmp/moa-prompt-$$.md"
  cat > "$prompt_file" << PROMPT
# MoA Review: 第${ch}章 (JP) / Chapter ${ch} (EN)

Read BOTH files and perform a $(PERSPECTIVE_LABELS "$perspective") review.

**JP file**: ${jp_file}
**EN file**: ${en_file} ($([[ -f "$en_file" ]] && echo "exists" || echo "NOT FOUND"))

## Review Requirements

$(
  case "$perspective" in
    logic)
      echo "- Check causal chain, timeline, character consistency, technology logic"
      echo "- Mark plot holes, contradictions, impossible scenarios"
      echo "- Verify EN version preserves logical meaning"
      ;;
    style)
      echo "- Identify cliché metaphors and overused expressions"
      echo "- Check sensory rotation (visual + 2 non-visual per scene)"
      echo "- Find show-vs-tell violations"
      echo "- Evaluate sentence rhythm variety"
      echo "- Check 三人称過去形 consistency"
      ;;
    authenticity)
      echo "- Verify technology claims (XOR, SkiaSharp, IEEE 754, BitLocker, PdfPig)"
      echo "- Check corporate process realism (日本企業の停職/監査/セキュリティ)"
      echo "- Identify anachronisms"
      echo "- Compare JP and EN tech descriptions for accuracy differences"
      ;;
    reader)
      echo "- Analyze pacing and tension curve"
      echo "- Identify information density problems"
      echo "- Evaluate emotional beats and character connection"
      echo "- Check chapter hook strength"
      echo "- Find immersion breakers"
      ;;
    all|aggregate)
      echo "- Synthesize ALL FOUR perspectives into one unified review"
      echo "- Prioritize findings as P1(修正必須)/P2(修正推奨)/P3(軽微)"
      echo "- Each finding must specify: problem, perspective(s), line range, suggested fix"
      ;;
  esac
)

## Output Format
### [P1|P2|P3] Problem description
- **問題**: (concrete issue)
- **視点**: (which perspective)
- **箇所**: (line reference)
- **修正案**: (specific fix direction)

Skip compliments. Focus on actionable issues only.
PROMPT

  echo "📝 Running review..."
  "${OPENCODE_CMD[@]}" \
    --title "MoA Review Ch${ch} ${perspective}" \
    "$(cat "$prompt_file")" 2>&1 | tee "$output_file" || true

  local lines
  lines=$(wc -l < "$output_file" 2>/dev/null || echo 0)
  echo "✅ Output saved: $output_file (${lines} lines)"
  echo ""
}

# ---- Aggregate reviews ----
run_aggregate() {
  local ch="$1"
  local output_file="${RESULTS_DIR}/review-ch${ch}-aggregate-${TIMESTAMP}.md"
  local review_files=()

  for p in logic style authenticity reader; do
    local f="${RESULTS_DIR}/review-ch${ch}-${p}-${TIMESTAMP}.md"
    [[ -f "$f" ]] && review_files+=("$f")
  done

  if [[ ${#review_files[@]} -eq 0 ]]; then
    echo "⚠️  No individual reviews found for Chapter ${ch}, running all perspectives first"
    for p in logic style authenticity reader; do
      run_review "$ch" "$p"
    done
    run_aggregate "$ch"
    return
  fi

  echo "━━━ Aggregating Chapter ${ch} (${#review_files[@]} reviews) ━━━"

  local prompt_file="/tmp/moa-aggregate-$$.md"
  {
    echo "# MoA Aggregate: 第${ch}章"
    echo ""
    echo "以下の${#review_files[@]}件のレビューを統合し、優先順位付きの修正リストにまとめてください。"
    echo ""
    echo "## 集約ルール"
    echo "- 同じ問題を複数の視点が指摘している場合は統合"
    echo "- P1(2+視点) > P2(単一視点で重要) > P3(軽微) の優先順位"
    echo "- 競合する修正案がある場合は、没入感を高める方を選択"
    echo ""
    echo "## レビュー結果"
    echo ""
    for f in "${review_files[@]}"; do
      echo "### === $(basename "$f") ==="
      cat "$f"
      echo ""
    done
  } > "$prompt_file"

  "${OPENCODE_CMD[@]}" \
    --title "MoA Aggregate Ch${ch}" \
    "$(cat "$prompt_file")" 2>&1 | tee "$output_file" || true

  echo "✅ Aggregate saved: $output_file"
}

# ---- Main ----
for ch in "${CHAPTERS[@]}"; do
  if [[ "$PERSPECTIVE" == "all" ]]; then
    for p in logic style authenticity reader; do
      run_review "$ch" "$p"
    done
    run_aggregate "$ch"
  elif [[ "$PERSPECTIVE" == "aggregate" ]]; then
    run_aggregate "$ch"
  else
    run_review "$ch" "$PERSPECTIVE"
  fi
done

rm -f /tmp/moa-prompt-$$.md /tmp/moa-aggregate-$$.md

echo "━━━ All done! ━━━"
echo "Results saved to: $RESULTS_DIR/"
ls -lh "$RESULTS_DIR"/
