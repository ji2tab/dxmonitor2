#!/bin/bash
# get_run.sh — dxmonitor2 の最新の版を取って入れる
#   curl -sL https://raw.githubusercontent.com/ji2tab/dxmonitor2/main/get_run.sh | sudo bash
#   版を指定するとき:  … | sudo bash -s W2-20270102a
#   インストーラへ渡せるのは環境変数だけです（引数は渡りません）。付けるときは sudo のあと:  … | sudo DXH_XCONV=no DXH_QSO_UPDATE=no bash
#   （`DXH_…=値 curl … | sudo bash` のように curl の前に付けても、届きません）
# 初めて入れるときと、公開版２ の入れ直しに使う。前の版（旧リポジトリの dxmonitor）が入っている機械では、何も変えずに止まる。
# main にまとめてある: 途中で切れて届いても、半分だけ動くことがない
main() {
set -euo pipefail
local REPO="ji2tab/dxmonitor2" API DLP REL PICK NAME URL SHA SIZE WORK="" d FREE OLD="" f NOW TTY=0 MIG=/var/lib/dxmonitor-migrate DX=/opt/dstar_ambe
API="https://api.github.com/repos/$REPO"; DLP="https://github.com/$REPO/releases/download/"
[ "$(id -u)" = 0 ] || { echo "止: sudo を付けて動かしてください"; exit 1; }
[ "$(uname -m)" = aarch64 ] || { echo "止: この配布物は 64bit の Raspberry Pi OS（arm64）用です（この機械は $(uname -m)）"; exit 1; }
if { : </dev/tty; } 2>/dev/null; then TTY=1; fi

# ---- 前の版が入っている機械では、何も取らず、何も変えずに止まる（見分けは画面の版の印。前の版には W2- などの印が無い）
if [ -f "$DX/static/app.js" ]; then
  grep -q "^const UI_BUILD='[A-Z][0-9]-" "$DX/static/app.js" || OLD=1
elif [ -e "$DX/live.py" ] || [ -e "$DX/dstar_ambe.py" ]; then OLD=1
elif [ -e "$DX/bin/dstar-live" ] && ! grep -qs '^[A-Z][0-9]-' /var/lib/dxmonitor/version; then OLD=1
fi
if [ -n "$OLD" ]; then
  echo "初代からの入れ直しは準備中です。今の版はそのまま使えます"
  echo "（この機械には前の版（ji2tab/dxmonitor）が入っています。何も変えていません）"
  exit 1
fi
if [ -f "$MIG/state" ]; then case "$(head -c 20 "$MIG/state" | tr -cd 'a-z')" in start|removing|removed|installed)
  echo "止: この機械には、入れ直しの途中の印（$MIG/state）があります。この 1 行では続けられません。何も変えていません"; exit 1 ;; esac; fi

if ! command -v python3 >/dev/null || ! command -v curl >/dev/null || ! command -v sha256sum >/dev/null; then
  echo "止: python3・curl・sha256sum が要ります（sudo apt-get install python3 curl coreutils）"; exit 1
fi

# ---- 配布元の版を調べる
if [ -n "${1:-}" ]; then
  echo "版 $1 を探します…"
  REL=$(curl -sfL --connect-timeout 15 --max-time 60 "$API/releases/tags/v$1") || REL=""
else
  echo "最新の版を探します…"
  REL=$(curl -sfL --connect-timeout 15 --max-time 60 "$API/releases?per_page=20") || REL=""
fi
PICK=$(printf '%s' "$REL" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for r in d if isinstance(d, list) else [d]:
    if r.get("draft"):
        continue
    for a in r.get("assets") or []:
        if str(a.get("name", "")).endswith(".run"):
            sums = ""                                   # 20270102a: 同じ Release の SHA256SUMS.txt（あれば）
            for b in r.get("assets") or []:
                if str(b.get("name", "")) == "SHA256SUMS.txt":
                    sums = str(b.get("browser_download_url", ""))
            print(a["name"]); print(a.get("browser_download_url", "")); print(a.get("digest") or "-"); print(a.get("size", 0)); print(sums); sys.exit(0)
') || true
NAME=$(sed -n 1p <<< "$PICK"); URL=$(sed -n 2p <<< "$PICK"); SHA=$(sed -n 3p <<< "$PICK"); SIZE=$(sed -n 4p <<< "$PICK"); SUMS_URL=$(sed -n 5p <<< "$PICK")
if [ -z "$NAME" ]; then
  echo "止: 配布物が見つかりません（ネットワークか、版の名前を確かめてください）。何も変えていません"; exit 1
fi
[[ "$NAME" =~ ^[A-Za-z0-9._-]+\.run$ ]] && [[ "$SIZE" =~ ^[0-9]+$ ]] || { echo "止: 配布物の名前か大きさが想定と違います。何も変えていません"; exit 1; }
case "$URL" in "$DLP"*) ;; *) echo "止: 配布物の場所が想定と違います。何も変えていません"; exit 1 ;; esac
[[ "$SHA" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "止: 配布元に sha256 の値がありません（確かめられないので入れません）。何も変えていません"; exit 1; }
if [ -n "$SUMS_URL" ]; then case "$SUMS_URL" in *..*|*%*|*\?*|*\#*) echo "止: SHA256SUMS.txt の場所が想定と違います。何も変えていません"; exit 1 ;; "$DLP"*) ;; *) echo "止: SHA256SUMS.txt の場所が想定と違います。何も変えていません"; exit 1 ;; esac; fi

# ---- 作業場所: /tmp がメモリ上の機械があるので、ディスクの上を選ぶ（展開したあとの大きさも見込む）
for d in /var/tmp /var/cache /tmp; do
  [ -d "$d" ] || continue
  case "$(df -PT "$d" 2>/dev/null | awk 'NR==2{print $2}')" in tmpfs|ramfs|"") continue ;; esac
  WORK="$d/dxmonitor-get"; break
done
[ -n "$WORK" ] || { echo "止: ディスク上の作業場所が見つかりません。何も変えていません"; exit 1; }
[ ! -L "$WORK" ] || { echo "止: $WORK がリンクになっています。消してからやり直してください"; exit 1; }
mkdir -p "$WORK"; chown root:root "$WORK"; chmod 700 "$WORK"
FREE=$(df -Pk "$WORK" | awk 'NR==2{print $4}')
if [ "${FREE:-0}" -lt $(( SIZE / 1024 * 5 + 51200 )) ]; then
  echo "止: $WORK の空きが足りません（要る: $(( (SIZE / 1024 * 5 + 51200) / 1024 )) MB、空き: $(( FREE / 1024 )) MB）。何も変えていません"; exit 1
fi

# ---- 取って、sha256 を確かめる
f="$WORK/$NAME"
if ! { [ -f "$f" ] && [ "sha256:$(sha256sum "$f" | cut -d' ' -f1)" = "$SHA" ]; }; then
  echo "取得中… $NAME（$(( SIZE / 1048576 )) MB）"
  curl -fL --progress-bar --connect-timeout 15 --retry 2 -o "$f.part" "$URL" || { rm -f "$f.part"; echo "止: 取得に失敗しました。何も変えていません。もう一度やり直してください"; exit 1; }
  NOW="sha256:$(sha256sum "$f.part" | cut -d' ' -f1)"
  if [ "$NOW" != "$SHA" ]; then
    rm -f "$f.part"; echo "止: 取った物の sha256 が、配布元の値と違います（途中で切れたか、すり替わっています）。何も変えていません"; exit 1
  fi
  mv -f "$f.part" "$f"
fi
# 20270102a: Release に SHA256SUMS.txt があるときは、その値とも合うこと（GitHub の digest だけに頼らない）。無ければ今までどおり
if [ -n "$SUMS_URL" ]; then
  curl -sfL --proto =https --proto-redir =https --connect-timeout 15 --max-time 60 -o "$WORK/SHA256SUMS.txt" "$SUMS_URL" \
    && [ "$(stat -c %s "$WORK/SHA256SUMS.txt")" -le 65536 ] || { rm -f "$WORK/SHA256SUMS.txt"; echo "止: SHA256SUMS.txt を取れません（確かめられないので入れません）。何も変えていません"; exit 1; }
  WANT=$(awk -v n="$NAME" '{ f = $2; sub(/^\*/, "", f) } f == n && length($1) == 64 && $1 !~ /[^0-9A-Fa-f]/ { print tolower($1); exit }' "$WORK/SHA256SUMS.txt")
  rm -f "$WORK/SHA256SUMS.txt"
  [ -n "$WANT" ] || { echo "止: SHA256SUMS.txt に、この配布物の値がありません（確かめられないので入れません）。何も変えていません"; exit 1; }
  [ "sha256:$WANT" = "$SHA" ] || { echo "止: SHA256SUMS.txt の値が、配布元の digest と違います。何も変えていません"; exit 1; }
fi
chmod 700 "$f"
echo "sha256 は配布元の値と同じです。"
export TMPDIR="$WORK"
# curl ... | sudo bash では標準入力がパイプなので、端末があれば端末につないで起動する
if [ "$TTY" = 1 ]; then
  "$f" </dev/tty || exit $?
else
  echo "キー入力ができないので、環境変数の答えで入れます（利用条件への同意は DXH_AGREE=yes。MMDVM・SoftAMBE・NEC は DXH_MMDVM_AGREE=yes など）。"
  "$f" </dev/null || exit $?
fi
rm -f "$f"
}
main "$@"; exit $?
