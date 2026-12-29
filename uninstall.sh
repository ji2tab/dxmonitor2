#!/bin/bash
# uninstall.sh — dxmonitor を機械から消す（初代 dxmonitor と 公開版２ の両方で使える）
#   sudo bash uninstall.sh         … プログラムを全部消す。設定ファイルは残す（もう一度入れると、その設定で動く）
#   sudo bash uninstall.sh --all   … 設定も、利用者 dstar も、全部消す
#   --yes を足すと、確認を聞かずに進みます
# main にまとめてある: curl から直接流したとき、途中で切れても、半分だけ動くことがない
main() {
set -euo pipefail
local ALL=0 YES=0 INTERNAL=0 a
for a in "$@"; do
  case "$a" in
    --all)      ALL=1 ;;
    --yes|-y)   YES=1 ;;
    --internal) INTERNAL=1; ALL=1; YES=1 ;;          # 入れ直し（migrate.sh）から: 利用者 dstar・記録・入れ直しの控えは残す
    -h|--help)  echo "使い方: sudo bash uninstall.sh [--all] [--yes]"; echo "  （何も付けない）設定を残して、プログラムを全部消す"; echo "  --all  設定も消す"; echo "  --yes  確認を聞かない"; return 0 ;;
    *) echo "知らない引数: $a"; return 1 ;;
  esac
done
[ "$(id -u)" = 0 ] || { echo "root で動かしてください:  sudo bash uninstall.sh"; return 1; }

local DX_DIR=/opt/dstar_ambe OLED_DIR=/opt/dxhotspot MMDVM_DIR=/opt/MMDVMHost VOC_DIR=/opt/vocoders
local STATE_DIR=/var/lib/dxmonitor MIG=/var/lib/dxmonitor-migrate
local SDDIR=/usr/lib/systemd/system-shutdown; [ -d /usr/lib/systemd ] || SDDIR=/lib/systemd/system-shutdown
local UNITS="dstar-live.service dxhotspot.service mmdvm-host.service dmrids-update.timer dmrids-update.service dxmonitor-update.service dxhotspot-oled.service dmrgateway.service"
local KEEP_DX="config.ini favorites.json nec_hosts.json xlx_hosts.json key.pem cert.pem" KEEP_HS="hotspot.ini" KEEP_MM="MMDVM-Host.ini"

if [ "$INTERNAL" != 1 ] && [ -d "$MIG" ]; then
  if [ -e "$MIG/lock" ] && ! flock -n "$MIG/lock" true; then echo "いま入れ直しをしている最中です。終わってから動かしてください（何も消していません）"; return 1; fi
fi

local VER="" n b f p d t s
VER=$(sed -n "s/^const UI_BUILD='\([^']*\)'.*/\1/p" "$DX_DIR/static/app.js" 2>/dev/null | head -1 || true)
[ -n "$VER" ] || { [ -f "$STATE_DIR/version" ] && VER=$(head -c 32 "$STATE_DIR/version" | tr -d ' \n\r') || true; }

# 自分で置いたボコーダー（この機械で作り直せないもの）。設定を残すときは、これも残す
local OWN=()
if [ -f "$DX_DIR/config.ini" ]; then
  while IFS= read -r p; do
    case "$p" in "$VOC_DIR"/*|"$DX_DIR"/*) ;; *) continue ;; esac
    case "$p" in *..*|*/qso_dv_dxm) continue ;; esac      # 20261225a: DroidStar のプラグインと MD-380 も残す（新しくは取れない）
    [ -f "$p" ] && [ ! -L "$p" ] && OWN+=("$p")
  done < <(awk '/^\[vocoder\./{v=1;next} /^\[/{v=0} v && /^(path|command)[ \t]*=/{sub(/^[^=]*=[ \t]*/,""); split($0,a," "); print a[1]}' "$DX_DIR/config.ini")
fi

if [ "$INTERNAL" != 1 ]; then
  echo "入っている版: ${VER:-（見つかりません）}"
  echo
  echo "消すもの:"
  echo "  ・dxmonitor の本体・画面・サービス、更新の道具、sudo の許可"
  echo "  ・MMDVM-Host（$MMDVM_DIR）、ソフトのボコーダー（$VOC_DIR）"
  if [ "$ALL" = 1 ]; then
    echo "  ・設定ファイル、お気に入り、証明書"
    echo "  ・利用者 dstar"
    echo "  ★ --all なので、設定も消えます。元に戻せません。"
  else
    echo
    echo "残すもの（もう一度入れると、この設定で動きます）:"
    for f in $KEEP_DX; do if [ -f "$DX_DIR/$f" ]; then echo "  $DX_DIR/$f"; fi; done
    if [ -f "$OLED_DIR/hotspot.ini" ]; then echo "  $OLED_DIR/hotspot.ini"; fi
    if [ -f "$MMDVM_DIR/MMDVM-Host.ini" ]; then echo "  $MMDVM_DIR/MMDVM-Host.ini"; fi
    for f in "${OWN[@]:-}"; do if [ -n "$f" ]; then echo "  $f（自分で置いたボコーダー）"; fi; done
    if [ -f "$STATE_DIR/auth/auth.json" ]; then echo "  $STATE_DIR/auth（画面のパスワード。元に戻せない形で入っています）"; fi
  fi
  echo
  echo "触らないもの: OS の Wi-Fi の設定、apt で入れたもの、mosquitto、起動の設定（UART・I2C・Bluetooth）"
  for d in /var/backups/dxmonitor-*; do if [ -d "$d" ]; then echo "  $d（入れ直しのときの控え。要らなければ手で消してください）"; fi; done
  echo
fi
if [ "$YES" != 1 ]; then
  # curl ... | sudo bash でも聞けるように、標準入力ではなく端末そのものから読む
  if { : </dev/tty; } 2>/dev/null; then
    t=""; read -r -p "消してよければ y を入力してください [y/N]: " t </dev/tty || true
    case "$t" in y|Y) ;; *) echo "やめました（何も消していません）"; return 0 ;; esac
  else
    echo "キー入力ができないので止めました。--yes を付けてください（何も消していません）"; return 1
  fi
fi

echo "-- サービスを止めて消します"
# DXM_KEEP_RUNNING（空白区切りのユニット名）: 初代からの切り替えの戻しで、いま動いている更新の道具を止めない・定義を消さない（20261228b）
keep_run() { case " ${DXM_KEEP_RUNNING:-} " in *" $1 "*) return 0 ;; esac; return 1; }
for s in $UNITS; do if keep_run "$s"; then continue; fi; systemctl disable --now "$s" >/dev/null 2>&1 || true; done
for s in $UNITS; do if keep_run "$s"; then continue; fi; rm -f "/etc/systemd/system/$s"; done
systemctl daemon-reload || true
systemctl reset-failed >/dev/null 2>&1 || true

echo "-- 道具と sudo の許可を消します"
rm -f /usr/local/bin/dmrids-update /usr/local/sbin/dxhotspot-wifi /usr/local/sbin/dxmonitor-update /usr/local/sbin/dxmonitor-password "$SDDIR/dxhotspot-oled" \
      /etc/sudoers.d/dxhotspot /etc/udev/rules.d/60-dxhotspot-i2c.rules /etc/modules-load.d/dxhotspot-i2c.conf
udevadm control --reload >/dev/null 2>&1 || true

keep_only() {                      # keep_only <フォルダ> <残すファイル名>... （残すものが無ければフォルダごと消す）
  local d=$1 keep n b left=0; shift; keep=" $* "
  [ -d "$d" ] && [ ! -L "$d" ] || return 0
  for n in "$d"/* "$d"/.[!.]*; do
    [ -e "$n" ] || [ -L "$n" ] || continue
    b=$(basename "$n")
    case "$keep" in *" $b "*) if [ -f "$n" ] && [ ! -L "$n" ]; then left=1; continue; fi ;; esac
    rm -rf -- "$n"
  done
  if [ "$left" = 0 ]; then rmdir "$d" 2>/dev/null || true; fi
}
if [ "$ALL" = 1 ]; then
  echo "-- フォルダを消します"
  rm -rf -- "$DX_DIR" "$OLED_DIR" "$MMDVM_DIR" "$VOC_DIR" /opt/DMRGateway "$STATE_DIR"
  if [ "$INTERNAL" != 1 ]; then
    rm -rf -- "$MIG"
    rm -f /var/log/dxmonitor-install.log /var/log/dxmonitor-update.log /var/log/dxmonitor-migrate.log
    if id dstar >/dev/null 2>&1; then
      echo "-- 利用者 dstar を消します"
      userdel -r dstar >/dev/null 2>&1 || userdel dstar >/dev/null 2>&1 || true
    fi
  fi
else
  echo "-- 本体・MMDVM-Host・ボコーダーを消します（設定は残します）"
  # NEC の一覧は、同意していない機械では .disabled/ に退避してある。設定なので元の場所へ戻してから残す
  if [ -f "$DX_DIR/.disabled/nec_hosts.json" ] && [ ! -L "$DX_DIR/.disabled" ] && [ ! -L "$DX_DIR/.disabled/nec_hosts.json" ] && [ ! -e "$DX_DIR/nec_hosts.json" ]; then
    mv -f "$DX_DIR/.disabled/nec_hosts.json" "$DX_DIR/"
  fi
  local KV="" KD=""
  for f in "${OWN[@]:-}"; do
    [ -n "$f" ] || continue
    if [ "$(dirname "$f")" = "$VOC_DIR" ]; then KV="$KV $(basename "$f")"; elif [ "$(dirname "$f")" = "$DX_DIR" ]; then KD="$KD $(basename "$f")"; fi
  done
  keep_only "$DX_DIR" $KEEP_DX $KD
  keep_only "$OLED_DIR" $KEEP_HS
  keep_only "$MMDVM_DIR" $KEEP_MM
  keep_only "$VOC_DIR" $KV
  rm -rf -- /opt/DMRGateway
  # 画面のパスワード（塩つきの scrypt。元に戻せない）は設定なので残す。ほかの印は消す（20261226e）
  if [ -d "$STATE_DIR" ] && [ ! -L "$STATE_DIR" ]; then
    for n in "$STATE_DIR"/* "$STATE_DIR"/.[!.]*; do case "$n" in "$STATE_DIR/auth") ;; *) if [ -e "$n" ] || [ -L "$n" ]; then rm -rf -- "$n"; fi ;; esac; done
    rmdir "$STATE_DIR" 2>/dev/null || true
  fi
fi
# 20261228b: 初代からの切り替えの門の残り（印・利用条件の写し・止めておく条件の drop-in）。残ると、無線機と一覧の取得が黙って止まる
GATE_DIRP=/var/lib/dxmonitor-agree; GATE_CHG=0      # 固定（root で動くので、環境変数では差し替えない。20261228b 見直し 軽い 1）
for s in mmdvm-host dmrids-update; do
  if [ -e "/etc/systemd/system/$s.service.d/dxm-agree.conf" ] || [ -e "/etc/systemd/system/$s.service.d/dxm-agree.conf.tmp" ]; then
    rm -f "/etc/systemd/system/$s.service.d/dxm-agree.conf" "/etc/systemd/system/$s.service.d/dxm-agree.conf.tmp"; GATE_CHG=1
    rmdir "/etc/systemd/system/$s.service.d" 2>/dev/null || true
  fi
done
if [ -d "$GATE_DIRP" ] && [ ! -L "$GATE_DIRP" ]; then rm -rf -- "$GATE_DIRP"; GATE_CHG=1; fi
if [ "$INTERNAL" != 1 ] && [ -e /etc/systemd/system/dxmonitor-migrate-boot.service ]; then   # 見張りは、入れ直しの戻しの間は残す（auto.sh が外す）
  systemctl disable dxmonitor-migrate-boot.service >/dev/null 2>&1 || true
  rm -f /etc/systemd/system/dxmonitor-migrate-boot.service; GATE_CHG=1
fi
if [ "$GATE_CHG" = 1 ]; then systemctl daemon-reload || true; fi
if [ "$INTERNAL" != 1 ]; then
  echo
  echo "消しました。"
  if [ "$ALL" != 1 ]; then
    echo "設定は残してあります。もう一度入れるとき:"
    echo "  curl -sL https://raw.githubusercontent.com/ji2tab/dxmonitor2/main/get_run.sh | sudo bash"
  fi
fi
return 0
}
main "$@"; exit $?
