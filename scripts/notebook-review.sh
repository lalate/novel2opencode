#!/bin/bash
# NotebookLM Review Pipeline — novel2hermes
# Uses the nlm CLI to query NotebookLM for editorial review
#
# Usage:
#   NBLANG=jp ./scripts/notebook-review.sh 1             # Review JP Chapter 1 (default)
#   NBLANG=en ./scripts/notebook-review.sh 4             # Review EN Chapter 4
#   ./scripts/notebook-review.sh 1-3                    # Review chapters 1-3
#   ./scripts/notebook-review.sh all                    # Review all chapters
#   ./scripts/notebook-review.sh 4 custom "..."         # Custom prompt
#
# Requires: nlm CLI (authenticated)
# Notebooks:
#   JP — "The 1-Pixel Gap" (907ebe7a)
#   EN — "The 1-Pixel Gap [EN]" (9c163019)

set -euo pipefail
cd "$(git rev-parse --show-toplevel 2>/dev/null || echo "$(dirname "$0")/..")"

# ── Config ──
NBLANG="${NBLANG:-jp}"  # jp or en (NOT LANG — system env var conflict)
TIMESTAMP=$(date '+%Y%m%d-%H%M%S')
RESULTS_DIR="results"
mkdir -p "$RESULTS_DIR"

if [[ "$NBLANG" == "en" ]]; then
  NOTEBOOK_ID="9c163019-b832-4484-a3b7-88b012f69b33"
  declare -A SOURCES
  SOURCES[1]="d826b389-5bcd-415e-b14e-8244b229ba89"
  SOURCES[2]="2f4b3c38-12e8-4794-9df7-cae27eba3a74"
  SOURCES[3]="4383f342-c5f0-4672-a993-b63b7507cd00"
  SOURCES[4]="2b34ab4e-d175-4d75-a92c-3bea9057abcc"
  SOURCES[5]="422da380-f72b-4b9d-8cdc-3a5b16746fc0"
  REF_SOURCES=""
  DEFAULT_PROMPT="You are a professional editor. Review Chapter CHAPTER from the perspective of technical suspense.
Evaluate on 4 axes: logical consistency, style/expression, period accuracy, and reader perspective.
Flag issues with P1(must fix)/P2(recommended)/P3(minor) priority.
Provide specific problems and concrete fixes for each issue."
else
  NOTEBOOK_ID="907ebe7a-3e4f-42f1-9ca9-1d65d989dcfd"
  declare -A SOURCES
  SOURCES[1]="94592c04-b750-406e-a076-24a09d663490"    # 第1章
  SOURCES[2]="0fd096fa-05e4-42b2-b02b-8c71d3e33d8d"    # 第2章
  SOURCES[3]="3dae7d10-4c9a-4edd-a0ff-c64f8ac9b36f"    # 第3章
  SOURCES[4]="a492ded9-108c-4e6e-b890-4dd198928605"    # 第4章
  SOURCES[5]="c3fb985b-923b-42d4-ab95-9a18fe3b7461"    # 第5章
  REF_SOURCES="dabf8f35-f86f-42d3-9d6c-13cb1323a12c,c1526159-af29-4700-a078-fce39947e570,806b2ef4-7c46-4bac-95b3-4025bd8e6282,79f8e43d-1044-4f37-810f-a25c374684a4"
  DEFAULT_PROMPT="あなたはプロの編集者です。第CHAPTER章をテクニカルサスペンスの観点からレビューしてください。
論理整合性、文体・表現、時代考証、読者視点の4軸で評価し、
修正が必要な問題点にはP1(修正必須)/P2(修正推奨)/P3(軽微)の優先度を付けてください。
各指摘には具体的な問題点と修正案を記載してください。"
fi

# ── Help ──
if [[ $# -eq 0 || "$1" == "help" || "$1" == "--help" ]]; then
  sed -n '3,12p' "$0"
  echo ""
  echo "環境変数:"
  echo "  NBLANG=jp|en    Notebook選択 (default: jp)"
  exit 0
fi

# ── Parse args ──
CHAPTER_SPEC="$1"
CUSTOM_PROMPT="${2:-}"
CUSTOM_PROMPT="${CUSTOM_PROMPT#\"}"
CUSTOM_PROMPT="${CUSTOM_PROMPT%\"}"

# Resolve chapter list
if [[ "$CHAPTER_SPEC" == "all" ]]; then
  CHAPTERS=(1 2 3 4 5)
elif [[ "$CHAPTER_SPEC" == *-* ]]; then
  START=$(echo "$CHAPTER_SPEC" | cut -d- -f1)
  END=$(echo "$CHAPTER_SPEC" | cut -d- -f2)
  CHAPTERS=($(seq "$START" "$END"))
else
  CHAPTERS=("$CHAPTER_SPEC")
fi

# ── Run review ──
for ch in "${CHAPTERS[@]}"; do
  if [[ -z "${SOURCES[$ch]:-}" ]]; then
    echo "⚠️  Chapter $ch: no source ID configured, skipping"
    continue
  fi

  SOURCE_ID="${SOURCES[$ch]}"
  PROMPT="${CUSTOM_PROMPT:-$DEFAULT_PROMPT}"
  PROMPT="${PROMPT//CHAPTER/$ch}"

OUTPUT_FILE="${RESULTS_DIR}/notebook-review-${NBLANG}-ch${ch}-${TIMESTAMP}.json"
echo "━━━ NotebookLM Review (${NBLANG}): Chapter ${ch} ━━━"

  # Build source-ids: chapter + references (if any)
  if [[ -n "$REF_SOURCES" ]]; then
    ALL_SOURCES="${SOURCE_ID},${REF_SOURCES}"
  else
    ALL_SOURCES="${SOURCE_ID}"
  fi

  nlm notebook query "$NOTEBOOK_ID" "$PROMPT" \
    --source-ids "$ALL_SOURCES" \
    --json 2>&1 | tee "$OUTPUT_FILE"

  echo ""
  echo "📄 Saved to: $OUTPUT_FILE"
  echo ""
done

echo "━━━ All done! ━━━"
ls -lh "$RESULTS_DIR"/notebook-review-* 2>/dev/null || true
