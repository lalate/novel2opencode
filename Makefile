# novel2hermes — MoA Review Pipeline Makefile
#
# Server mode (headless, TUIを開かずに実行):
#   Terminal 1: make server-start       # opencode serve 起動
#   Terminal 2: make review CHAPTER=4   # サーバーにジョブを投げる
#
# TUI mode (対話的):
#   make review CHAPTER=4

SHELL := bash
.ONESHELL:
.SHELLFLAGS := -eu -o pipefail -c

CHAPTER ?= 1
PERSPECTIVE ?= all
QUERY ?=
SERVER_PORT ?= 4096
SERVER_PID_FILE ?= .opencode-server.pid

.PHONY: help review review-all review-quick aggregate results clean dirs
.PHONY: server-start server-stop server-status
.PHONY: notebook-review notebook-review-all

help:
	@echo "$$PROJECT_NAME$$ — 執筆パイプライン"
	@echo ""
	@echo "=== レビュー実行 ==="
	@echo "  make review CHAPTER=1          # 第1章 全4視点＋集約"
	@echo "  make review CHAPTER=1-3        # 第1〜3章"
	@echo "  make review-all                # 全章"
	@echo "  make review-quick CHAPTER=3 PERSPECTIVE=reader  # 単視点のみ"
	@echo "  make aggregate CHAPTER=2       # 既存レビューを集約"
	@echo ""
	@echo "=== サーバー管理 (headlessモード) ==="
	@echo "  make server-start              # opencode serve 起動"
	@echo "  make server-status             # サーバー状態確認"
	@echo "  make server-stop               # サーバー停止"
	@echo ""
	@echo "=== NotebookLM レビュー ==="
	@echo "  make notebook-review CHAPTER=4        # NotebookLMでレビュー"
	@echo "  make notebook-review-all              # 全章"
	@echo "  NBLANG=en make notebook-review CHAPTER=2 # EN版をレビュー"
	@echo "  make notebook-review QUERY='カスタム質問'"
	@echo ""
	@echo "=== ユーティリティ ==="
	@echo "  make results                   # 結果一覧"
	@echo "  make clean                     # 結果削除"

# ─── サーバー管理 ────────────────────────────────────────────

server-start:
	@if lsof -i :$(SERVER_PORT) >/dev/null 2>&1; then
		echo "✅ 既にサーバーが port $(SERVER_PORT) で起動中です"
		exit 0
	fi
	@echo "🚀 opencode serve を port $(SERVER_PORT) で起動します..."
	@nohup opencode serve --port $(SERVER_PORT) --print-logs \
		> .opencode-server.log 2>&1 &
	@echo "$$!" > $(SERVER_PID_FILE)
	@sleep 2
	@if lsof -i :$(SERVER_PORT) >/dev/null 2>&1; then
		echo "✅ サーバー起動 (PID: $$(cat $(SERVER_PID_FILE)))"
		echo "   ログ: .opencode-server.log"
	else
		echo "❌ 起動に失敗しました。.opencode-server.log を確認してください"
		rm -f $(SERVER_PID_FILE)
		exit 1
	fi

server-status:
	@if lsof -i :$(SERVER_PORT) >/dev/null 2>&1; then
		echo "✅ opencode serve は port $(SERVER_PORT) で稼働中"
		if [[ -f $(SERVER_PID_FILE) ]]; then
			echo "   PID: $$(cat $(SERVER_PID_FILE))"
		fi
		echo "   接続先: http://127.0.0.1:$(SERVER_PORT)"
	else
		echo "❌ opencode serve は起動していません"
		echo "   make server-start で起動できます"
	fi

server-stop:
	@if [[ ! -f $(SERVER_PID_FILE) ]]; then
		echo "⚠️  PIDファイルが見つかりません"
		echo "   手動停止: pkill -f 'opencode serve'"
		exit 0
	fi
	@echo "🛑 サーバー停止中 (PID: $$(cat $(SERVER_PID_FILE)))..."
	@kill $$(cat $(SERVER_PID_FILE)) 2>/dev/null || true
	@rm -f $(SERVER_PID_FILE)
	@echo "✅ 停止しました"

# ─── レビュー実行 ──────────────────────────────────────────────

review: dirs
	@./scripts/moa-review.sh "$(CHAPTER)"

review-all: dirs
	@./scripts/moa-review.sh all

review-quick: dirs
	@./scripts/moa-review.sh "$(CHAPTER)" "$(PERSPECTIVE)"

aggregate: dirs
	@./scripts/moa-review.sh "$(CHAPTER)" aggregate

# ─── NotebookLM レビュー ──────────────────────────────────────────

notebook-review: dirs
	@./scripts/notebook-review.sh "$(CHAPTER)" "$(QUERY)"

notebook-review-all: dirs
	@./scripts/notebook-review.sh all "$(QUERY)"

# ─── ユーティリティ ──────────────────────────────────────────

results:
	@echo "=== 保存済みレビュー結果 ==="
	@ls -lh results/ 2>/dev/null || echo "(結果はまだありません)"
	@echo ""
	@echo "=== サーバーログ ==="
	@tail -5 .opencode-server.log 2>/dev/null || echo "(ログなし)"

dirs:
	@mkdir -p results

clean:
	@echo "🧹 レビュー結果を削除します..."
	@rm -rf results/
	@echo "完了"

.PHONY: help review review-all review-quick aggregate results clean dirs \
        server-start server-stop server-status \
        notebook-review notebook-review-all
