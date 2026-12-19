#!/bin/bash
# get_run.sh — dxmonitor2（公開版２）の Release から .run を取得してインストール
#   sudo bash get_run.sh           … 最新版
#   sudo bash get_run.sh W2-20261218a … 版を指定
set -euo pipefail

REPO="ji2tab/dxmonitor2"
API="https://api.github.com/repos/$REPO"

if [ -n "${1:-}" ]; then
  echo "Release v$1 を探します…"
  REL=$(curl -sf "$API/releases/tags/v$1") || { echo "止: v$1 が見つかりません"; exit 1; }
else
  echo "最新の Release を探します…"
  REL=$(curl -sf "$API/releases" \
    | python3 -c "import json,sys
for r in json.load(sys.stdin):
    if any(a['name'].endswith('.run') for a in r.get('assets',[])):
        print(json.dumps(r)); break" 2>/dev/null)
  [ -n "$REL" ] || { echo "止: .run のある Release がありません"; exit 1; }
fi

RUN_NAME=$(echo "$REL" | python3 -c "import json,sys
for a in json.load(sys.stdin).get('assets',[]):
    if a['name'].endswith('.run'): print(a['name']); break" 2>/dev/null)
DL_URL=$(echo "$REL" | python3 -c "import json,sys
for a in json.load(sys.stdin).get('assets',[]):
    if a['name'].endswith('.run'): print(a['browser_download_url']); break" 2>/dev/null)
[ -n "$DL_URL" ] || { echo "止: .run がありません"; exit 1; }

# ---- 作業場所を選ぶ
# /tmp をメモリ上（tmpfs）に置く機械がある。そこで 36MB の .run を展開すると
# メモリの少ない機械（Pi Zero 2 W など）ではスワップを食い潰して止まる。
# ディスクに載っているフォルダを選び、.run の展開先（TMPDIR）もそこにする。
ondisk() {
  case "$(df -P -T "$1" 2>/dev/null | awk 'NR==2{print $2}')" in
    tmpfs|ramfs|"") return 1 ;;
    *) return 0 ;;
  esac
}
WORK=""
for d in /var/tmp /var/cache /tmp; do
  [ -d "$d" ] && ondisk "$d" && { WORK="$d/dxmonitor-get"; break; }
done
if [ -z "$WORK" ]; then
  WORK=/tmp/dxmonitor-get
  echo "注意: ディスク上の作業場所が見つかりません。$WORK（メモリ上）を使います。"
fi
mkdir -p "$WORK"
export TMPDIR="$WORK"

FREE=$(df -Pk "$WORK" | awk 'NR==2{print $4}')
[ "${FREE:-0}" -ge 204800 ] || {
  echo "止: $WORK の空きが足りません（$((FREE/1024))MB）。200MB 以上空けてください"; exit 1; }

echo "取得中… $RUN_NAME  （作業場所 $WORK、空き $((FREE/1024))MB）"
curl -fL --progress-bar "$DL_URL" -o "$WORK/$RUN_NAME" || { echo "止: 取得に失敗しました"; exit 1; }

SIZE=$(stat -c%s "$WORK/$RUN_NAME" 2>/dev/null || stat -f%z "$WORK/$RUN_NAME" 2>/dev/null)
[ "$SIZE" -gt 1000000 ] || { echo "止: ファイルが小さすぎます"; rm -f "$WORK/$RUN_NAME"; exit 1; }
chmod +x "$WORK/$RUN_NAME"
echo "インストール… ($(du -h "$WORK/$RUN_NAME" | cut -f1))"
"$WORK/$RUN_NAME"

echo
echo "取得した .run は $WORK/$RUN_NAME に残してあります（要らなければ消してください）。"
