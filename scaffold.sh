#!/bin/bash
# scaffold.sh — novel2hermes-template から新規小説プロジェクトを生成する
#
# Usage:
#   bash scaffold.sh my-new-novel
#   bash scaffold.sh my-new-novel ~/projects/Novel/works
#
# 生成後:
#   cd ~/projects/Novel/works/my-new-novel
#   cat SETUP.txt  # 次のステップを表示

set -euo pipefail

# ── Color ──
RED='\033[0;31m'
GREEN='\033[0;32m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# ── Args ──
PROJECT_NAME="${1:-}"
TARGET_DIR="${2:-$HOME/projects/Novel/works}"

if [[ -z "$PROJECT_NAME" ]]; then
  echo -e "${RED}Usage: bash scaffold.sh <project-name> [target-dir]${NC}"
  echo ""
  echo "Example:"
  echo "  bash scaffold.sh my-next-novel"
  echo "  bash scaffold.sh my-next-novel ~/projects/Novel/works"
  exit 1
fi

# Validate project name (alphanumeric, hyphens, underscores only)
if [[ ! "$PROJECT_NAME" =~ ^[a-zA-Z0-9_-]+$ ]]; then
  echo -e "${RED}Error: Project name must contain only letters, numbers, hyphens, and underscores.${NC}"
  exit 1
fi

TEMPLATE_DIR="$(cd "$(dirname "$0")" && pwd)"
DEST_DIR="$TARGET_DIR/$PROJECT_NAME"

# ── Check ──
if [[ -d "$DEST_DIR" ]]; then
  echo -e "${RED}Error: $DEST_DIR already exists.${NC}"
  exit 1
fi

# ── Create project directory ──
echo -e "${CYAN}━━━ Creating project: $PROJECT_NAME ━━━${NC}"
echo "  Template: $TEMPLATE_DIR"
echo "  Destination: $DEST_DIR"

mkdir -p "$DEST_DIR"

# ── Copy files, replacing placeholders ──
echo ""
echo "Copying files..."

copy_and_subst() {
  local src="$1"
  local rel_path="${src#$TEMPLATE_DIR/}"
  local dst="$DEST_DIR/$rel_path"

  # Create parent dir if needed
  mkdir -p "$(dirname "$dst")"

  if [[ -d "$src" ]]; then
    mkdir -p "$dst"
  else
    perl -pe 's|\$\$PROJECT_NAME\$\$|'"$PROJECT_NAME"'|g' "$src" > "$dst"
    # Preserve executable bit
    if [[ -x "$src" ]]; then
      chmod +x "$dst"
    fi
    echo "  📄 $rel_path"
  fi
}

export -f copy_and_subst
export TEMPLATE_DIR DEST_DIR PROJECT_NAME

# Use find to traverse all files, excluding .git
find "$TEMPLATE_DIR" \
  -not -path '*/.git/*' \
  -not -name '.git' \
  -not -name 'scaffold.sh' \
  -not -name '*.swp' \
  -not -name '*.swo' \
  | while read -r item; do
    # Skip the template root itself
    [[ "$item" == "$TEMPLATE_DIR" ]] && continue
    copy_and_subst "$item"
  done

# Also copy scaffold.sh itself (without substitution)
cp "$TEMPLATE_DIR/scaffold.sh" "$DEST_DIR/scaffold.sh"
chmod +x "$DEST_DIR/scaffold.sh"
echo "  📄 scaffold.sh"

# ── git init ──
echo ""
echo -e "${CYAN}Initializing git repository...${NC}"
cd "$DEST_DIR"
git init -q
echo "  ✅ Git repo initialized"

# ── Create optional files ──

# Create empty novel/en/ directory (for English translations)
mkdir -p "$DEST_DIR/novel/en"

# Create initial facts.db placeholder (vecmemori)
touch "$DEST_DIR/facts.db"
echo "  📄 facts.db (vecmemori placeholder)"

# ── Display next steps ──
cat > "$DEST_DIR/SETUP.txt" << SETUP
==========================================================
  「$PROJECT_NAME」— セットアップ完了
==========================================================

次のステップ:

1. cd $DEST_DIR
2. opencode でプロジェクトを開く
   opencode .

3. NotebookLM レビューを使う場合:
   a. nlm notebook create "$PROJECT_NAME"
       → NOTEBOOK_ID を控える
   b. scripts/notebook-review.sh の NOTEBOOK_ID を書き換える
   c. nlm source add <NOTEBOOK_ID> --file novel/第1章.md (各章)

4. 企画を始める:
   proposal.md を編集して企画書を作成
   → make review CHAPTER=1 で MoA レビュー

5. 執筆を始める:
   novel/第1章.md を作成
   英語版: novel/en/Chapter1.md

==========================================================

既存の novel2hermes パイプラインの詳細:
  ~/novel2hermes_jp/references/
  → planning-workflow.md, writing-workflow.md, revision-workflow.md
SETUP

echo ""
echo -e "${GREEN}✅ Project '$PROJECT_NAME' created at:${NC}"
echo "   $DEST_DIR"
echo ""
echo -e "${CYAN}━━━ Next Steps ━━━${NC}"
cat "$DEST_DIR/SETUP.txt"
