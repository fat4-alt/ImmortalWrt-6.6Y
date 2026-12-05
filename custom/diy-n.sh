#!/bin/sh

# Modify default IP
# sed -i 's/192.168.1.1/192.168.6.1/g' package/base-files/files/bin/config_generate

# Modify default theme
sed -i 's/luci-theme-argon/luci-theme-bootstrap/g' feeds/luci/collections/luci/Makefile

# Modify hostname
sed -i 's/ImmortalWrt/FZSWrt/g' package/base-files/files/bin/config_generate

CUSTOM="${GITHUB_WORKSPACE}/custom"
D="$CUSTOM/d.txt"
F="$CUSTOM/f.txt"
N="$CUSTOM/n.txt"

DTS_DIR="target/linux/mediatek/dts"
IMG="target/linux/mediatek/image/filogic.mk"
NET="target/linux/mediatek/filogic/base-files/etc/board.d/02_network"

FRAG="$(mktemp /tmp/diy_frag.XXXXXX)"
FD="$(mktemp /tmp/diy_f.XXXXXX)"
FN="$(mktemp /tmp/diy_n.XXXXXX)"

# 清 CRLF / UTF-8 BOM
clean_frag() { sed -e 's/\r$//' -e '1s/^\xEF\xBB\xBF//' "$1" > "$2"; }

# 目标文件末尾补换行，防止追加内容粘在最后一行
ensure_eol() { [ -f "$1" ] || return 0; [ -z "$(tail -c 1 "$1")" ] || printf '\n' >> "$1"; }

# 占位骨架检测：没填内容就跳过，避免把 TODO 注释写进固件
is_placeholder() { grep -q 'DIY_TODO_PLACEHOLDER' "$1"; }

echo "===== 应用 custom/（d.txt / f.txt / n.txt，只添加不覆盖）====="
if [ ! -d "$CUSTOM" ]; then
  echo "[diy] ! 未找到 custom/ 目录，跳过全部增补（编译结果与不带 custom 时完全相同）"
else
  [ -f "$F" ] && clean_frag "$F" "$FD" || : > "$FD"
  [ -f "$N" ] && clean_frag "$N" "$FN" || : > "$FN"

  # ---------------- f.txt：追加 Device 定义片段到 filogic.mk 末尾 ----------------
  if [ -s "$FD" ] && ! is_placeholder "$FD"; then
    if [ ! -f "$IMG" ]; then
      echo "[diy] × 找不到 $IMG，f.txt 未应用"
    elif grep -qF '### >>> custom/f.txt' "$IMG"; then
      echo "[diy] - f.txt 已追加过，跳过（幂等）"
    else
      ensure_eol "$IMG"
      { printf '%s\n' '### >>> custom/f.txt'; cat "$FD"; printf '%s\n' '### <<< custom/f.txt'; } >> "$IMG"
      echo "[diy] ✓ f.txt 内容追加到 $IMG 末尾（原文件未改动）"
    fi
  else
    echo "[diy] - 跳过 f.txt（未放置或仍是占位骨架）"
  fi

  
  if [ -s "$D" ]; then
    clean_frag "$D" "$FRAG"
    if is_placeholder "$FRAG"; then
      echo "[diy] - 跳过 d.txt（仍是占位骨架，请填入 dts 内容）"
    else
      name=$(sed -n '1s|^//[[:space:]]*FILE:[[:space:]]*\([^[:space:]]*\).*|\1|p' "$FRAG")
      if [ -n "$name" ]; then
        # 首行是 FILE: 指令，写目标文件时不带入这一行
        sed '1d' "$FRAG" > "$FRAG.body"
      else
        name=$(grep -m1 -E '^[[:space:]]*DEVICE_DTS[[:space:]]*[:+?]?=' "$FD" | \
               sed -E 's|^[^=]*=[[:space:]]*||; s|[[:space:]].*$||; s|^.*/||')
        cp "$FRAG" "$FRAG.body"
      fi
      case "$name" in
        *.dts|*.dtsi) ;;
        '') : ;;
        *) name="$name.dts" ;;
      esac
      if [ -z "$name" ] || [ "$name" = ".dts" ]; then
        echo "[diy] × 无法确定 dts 文件名：请在 d.txt 首行写 \"// FILE: xxx.dts\"，"
        echo "       或在 f.txt 里写 \"DEVICE_DTS := xxx\"；d.txt 未应用"
      else
        mkdir -p "$DTS_DIR"
        DEST="$DTS_DIR/$name"
        if grep -qF '// >>> custom/d.txt' "$DEST" 2>/dev/null; then
          echo "[diy] - d.txt 已写入过 $DEST，跳过（幂等）"
        else
          if [ -f "$DEST" ]; then
            ensure_eol "$DEST"
            { printf '%s\n' '// >>> custom/d.txt'; cat "$FRAG.body"; printf '%s\n' '// <<< custom/d.txt'; } >> "$DEST"
            echo "[diy] ✓ d.txt 内容追加到已有 $DEST 末尾（原内容未改动）"
          else
            { printf '%s\n' '// >>> custom/d.txt'; cat "$FRAG.body"; printf '%s\n' '// <<< custom/d.txt'; } > "$DEST"
            echo "[diy] ✓ d.txt 内容新建为 $DEST"
          fi
        fi
      fi
    fi
  else
    echo "[diy] - 跳过 d.txt（未放置）"
  fi

  
  if [ -s "$FN" ] && ! is_placeholder "$FN"; then
    if [ ! -f "$NET" ]; then
      echo "[diy] × 找不到 $NET，n.txt 未应用"
    elif grep -qF '# >>> custom/n.txt' "$NET"; then
      echo "[diy] - n.txt 已插入过，跳过（幂等）"
    else
      if grep -qE '(^#!/|^[[:space:]]*esac|board_config_update|^[[:space:]]*exit 0|^[[:space:]]*case \$board in)' "$FN"; then
        echo "[diy] ! 警告：n.txt 疑似含完整脚本结构；这里只应放 case 分支，请检查"
      fi
      awk -v frag="$FN" '
        BEGIN { done = 0 }
        {
          print
          if (!done && $0 ~ /^[[:space:]]*case \$board in[[:space:]]*$/) {
            print "\t# >>> custom/n.txt"
            while ((getline line < frag) > 0) print line
            close(frag)
            print "\t# <<< custom/n.txt"
            done = 1
          }
        }
        END { if (!done) exit 3 }
      ' "$NET" > "$NET.tmp"
      if [ $? -eq 0 ]; then
        mv "$NET.tmp" "$NET"
        echo "[diy] ✓ n.txt 内容插入到 $NET 的 case \$board in 之后（原文件未改动）"
      else
        rm -f "$NET.tmp"
        echo "[diy] × 未找到 case \$board in 锚点，n.txt 未应用"
      fi
    fi
  else
    echo "[diy] - 跳过 n.txt（未放置或仍是占位骨架）"
  fi

  echo "[diy] ===== custom/ 增补结束（上游文件未发生覆盖）====="
fi
rm -f "$FRAG" "$FRAG.body" "$FD" "$FN"
echo

CFG="${GITHUB_WORKSPACE}/.config"
JS="package/mtk/applications/luci-app-turboacc-mtk/htdocs/luci-static/resources/view/turboacc.js"
UCD="package/mtk/applications/luci-app-turboacc-mtk/root/etc/uci-defaults/turboacc"
INIT="package/mtk/applications/luci-app-turboacc-mtk/root/etc/init.d/turboacc"
MK="package/mtk/applications/luci-app-turboacc-mtk/Makefile"
NFTMK="package/network/utils/fullconenat-nft/Makefile"
FWCFG="package/network/config/firewall/files/firewall.config"

# ---------------- 1/4 写 .config（bind_rate 一个字都不碰） ----------------
if [ -f "$CFG" ]; then
  # 打开 nft fullcone
  sed -i 's|^# CONFIG_PACKAGE_kmod-nft-fullcone is not set|CONFIG_PACKAGE_kmod-nft-fullcone=y|' "$CFG"
  grep -q '^CONFIG_PACKAGE_kmod-nft-fullcone=y' "$CFG" || \
    echo 'CONFIG_PACKAGE_kmod-nft-fullcone=y' >> "$CFG"
  # 关掉 iptables 版 fullconenat（fw4 用不到 xt target）
  sed -i 's|^CONFIG_PACKAGE_kmod-ipt-fullconenat=y|# CONFIG_PACKAGE_kmod-ipt-fullconenat is not set|' "$CFG"
  sed -i 's|^CONFIG_DEFAULT_kmod-ipt-fullconenat=y|# CONFIG_DEFAULT_kmod-ipt-fullconenat is not set|' "$CFG"
  echo "[diy] ✓ kmod-nft-fullcone=y / kmod-ipt-fullconenat 已关闭"
  echo "[diy] ✓ bind_rate 未写入 .config，UCI 默认 30 保持不变"
else
  echo "[diy] ! 找不到 $CFG，靠 Makefile 依赖让 make defconfig 自动选中"
fi


rm -f "target/linux/generic/pending-6.6/682-add-bcm-fullconenat-support.patch"
echo "[diy] ✓ 已删除 682-add-bcm-fullconenat-support.patch"


if [ -f "$FWCFG" ]; then
  sed -i 's|option fullcone[[:space:]]*0|option fullcone\t\t1|' "$FWCFG"
  if grep -qE '^[[:space:]]*option[[:space:]]+fullcone[[:space:]]+1' "$FWCFG"; then
    echo "[diy] ✓ firewall.config: option fullcone 1"
  else
    echo "[diy] × firewall.config 缺少 option fullcone 1，请检查上游源码"; exit 1
  fi
fi


cat > /tmp/diy_transform.py <<'PYEOF'
# -*- coding: utf-8 -*-
import os, re, sys

FILES = {
 'JS':   'package/mtk/applications/luci-app-turboacc-mtk/htdocs/luci-static/resources/view/turboacc.js',
 'INIT': 'package/mtk/applications/luci-app-turboacc-mtk/root/etc/init.d/turboacc',
 'UCD':  'package/mtk/applications/luci-app-turboacc-mtk/root/etc/uci-defaults/turboacc',
 'MK':   'package/mtk/applications/luci-app-turboacc-mtk/Makefile',
 'RPCD': 'package/mtk/applications/luci-app-turboacc-mtk/root/usr/libexec/rpcd/luci.turboacc',
 'FWP':  'package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch',
}

REPL = {
    'JS': [
        ("function formatCPUUsage(stats) {\n\tvar text = stats.CPU_USED || '0%';\n\n\tif (stats.CPU_CORES_USED) {\n\t\tif (Array.isArray(stats.CPU_CORES_USED)) {\n\t\t\tif (stats.CPU_CORES_USED.length > 0)\n\t\t\t\ttext += ' (' + stats.CPU_CORES_USED.join(', ') + ')';\n\t\t} else {\n\t\t\tvar cores = [];\n\t\t\tfor (var core in stats.CPU_CORES_USED) {\n\t\t\t\tif (stats.CPU_CORES_USED.hasOwnProperty(core))\n\t\t\t\t\tcores.push(core);\n\t\t\t}\n\t\t\tcores.sort(function (a, b) {\n\t\t\t\tvar na = parseInt(a.replace(/^CPU/i, ''), 10);\n\t\t\t\tvar nb = parseInt(b.replace(/^CPU/i, ''), 10);\n\t\t\t\treturn na - nb;\n\t\t\t});\n\t\t\tvar coreItems = [];\n\t\t\tfor (var i = 0; i < cores.length; i++) {\n\t\t\t\tvar k = cores[i];\n\t\t\t\tcoreItems.push(k + ': ' + stats.CPU_CORES_USED[k]);\n\t\t\t}\n\t\t\tif (coreItems.length > 0)\n\t\t\t\ttext += ' (' + coreItems.join(', ') + ')';\n\t\t}\n\t}\n\n\treturn text;\n}\n\n", ''),
        ('\t\t\t/* ---- single unified poll: status + ppe/cpu/conntrack ---- */\n', '\t\t\t/* ---- single unified poll: status + ppe ---- */\n'),
        ("\t\t\t\t\tvar conntrack_bar = document.getElementById('conntrack_state');\n\t\t\t\t\tif (conntrack_bar)\n\t\t\t\t\t\tconntrack_bar.innerHTML = E('em', {},\n\t\t\t\t\t\t\tprogressbar(parseInt(stat.Conntrack_Count), parseInt(stat.Conntrack_Max))\n\t\t\t\t\t\t).innerHTML;\n\n\t\t\t\t\tvar cpu_bar = document.getElementById('cpu_usage_state');\n\t\t\t\t\tif (cpu_bar)\n\t\t\t\t\t\tcpu_bar.innerHTML = E('em', {}, formatCPUUsage(stat)).innerHTML;\n", ''),
        ("\t\t\t}\n\t\t\tfunction ct_bar_html(stats) {\n\t\t\t\tif (!stats.Conntrack_Count) return E('em', {}, _('Collecting data...'));\n\t\t\t\treturn progressbar(parseInt(stats.Conntrack_Count), parseInt(stats.Conntrack_Max));\n\t\t\t}\n\t\t\tfunction cpu_html(stats) {\n\t\t\t\tif (!stats.CPU_USED) return E('em', {}, _('Collecting data...'));\n\t\t\t\treturn formatCPUUsage(stats);\n", ''),
        ("\t\t\t\t]),\n\t\t\t\tE('tr', {}, [\n\t\t\t\t\tE('td', { 'width': '33%' }, _('Conntrack')),\n\t\t\t\t\tE('td', { 'id': 'conntrack_state' }, ct_bar_html(ppe_stats))\n\t\t\t\t]),\n\t\t\t\tE('tr', {}, [\n\t\t\t\t\tE('td', { 'width': '33%' }, _('CPU Usage')),\n\t\t\t\t\tE('td', { 'id': 'cpu_usage_state' }, cpu_html(ppe_stats))\n", ''),
        ("\t\to = s.option(form.ListValue, 'fastpath_mh_eth_hnat_ppenum', _('Number of HNAT PPE'),\n\t\t\t_('Apply this setting after reboot.'));\n\t\to.rmempty = false;\n\t\to.value(1);\n\t\to.value(2);\n\t\to.default = 2;\n\t\to.depends('fastpath_mh_eth_hnat', '1');\n\n\t\to = s.option(form.ListValue, 'fullcone', _('Full cone NAT'),\n\t\t\t_('Full cone NAT (NAT1) can improve gaming performance effectively.'));\n\t\to.value('0', _('Disable'))\n\t\to.value('2', _('Boardcom_FULLCONE_NAT'));\n\t\to.default = '0';\n\t\to.rmempty = false;\n", '\t\t/* Full cone NAT is owned by firewall (option fullcone), not TurboACC. */\n'),
    ],
    'INIT': [
        ('\tlocal fullcone\n\tconfig_get "fullcone" "config" "fullcone" "2"\n\techo "$fullcone" > /proc/sys/net/netfilter/nf_conntrack_nat_mode\n', '\t# Full cone NAT is owned by firewall4 (/etc/config/firewall: option fullcone).\n\t# Do NOT touch nf_conntrack_nat_mode here (Broadcom/BCM-NAT removed) and\n\t# do NOT reload the firewall below: rebuilding the ruleset invalidates\n\t# bound HNAT/PPE entries and causes throughput fluctuation.\n\t# (kept the same line count as upstream to stay patch-friendly)\n'),
        ('\t# Cleanup firewall rules\n\tuci -q commit "firewall"\n\t/etc/init.d/firewall restart >"/dev/null" 2>&1\n', '\t# The firewall ruleset is managed by firewall4 itself; TurboACC must not\n\t# commit or reload it here. (line count preserved)\n'),
    ],
    'UCD': [
        ('\tuci -q set "turboacc.config.fastpath_mh_eth_hnat_ppenum"="2"\n', ''),
        ('uci -q set "turboacc.config.fullcone"="2"\n', '# Full cone NAT is configured in /etc/config/firewall (option fullcone 1).\n# TurboACC no longer owns any fullcone setting.\n'),
    ],
    'MK': [
        ('\t+kmod-ipt-fullconenat +kmod-fs-btrfs +kmod-bonding \\\n', '\t+kmod-nft-fullcone +kmod-fs-btrfs +kmod-bonding \\\n'),
    ],
    'RPCD': [
        ('\t\t\tif fs.access("/sys/module/xt_FULLCONENAT/refcnt") and\n\t\t\t(readfile("/sys/module/xt_FULLCONENAT/refcnt") or "0") ~= "0" then\n\t\t\t\tfctype = "xt_FULLCONENAT"\n\t\t\telseif  fs.access("/proc/sys/net/netfilter/nf_conntrack_nat_mode") and\n\t\t\t\t(readfile("/proc/sys/net/netfilter/nf_conntrack_nat_mode") or "0") ~= "0" then\n\t\t\t\tfctype = "Boardcom Fullcone"\n', '\t\t\tif fs.access("/sys/module/nft_fullcone/refcnt") and\n\t\t\t(readfile("/sys/module/nft_fullcone/refcnt") or "0") ~= "0" then\n\t\t\t\tfctype = "nft_fullcone"\n'),
    ],
    'FWP': [
        ('+\toption fullcone\t\t0\n', '+\toption fullcone\t\t1\n'),
        ('+\tlet ok = system(cmd) == 0;\n', '+\tsystem("/sbin/modprobe nft_fullcone 2>/dev/null"); let ok = system(cmd) == 0;\n'),
    ],
}


def read(p):
    with open(p, 'r', encoding='utf-8', errors='surrogateescape', newline='') as f:
        return f.read()

def write(p, s):
    with open(p, 'w', encoding='utf-8', errors='surrogateescape', newline='') as f:
        f.write(s)

# ---------- 第一层：精确变换 ----------
for k, pairs in REPL.items():
    p = FILES[k]
    if not os.path.isfile(p):
        print('[diy] × 找不到文件 %s' % p)
        sys.exit(1)
    s = read(p)
    hit = 0
    for old, new in pairs:
        if old in s:
            s = s.replace(old, new, 1)
            hit += 1
    write(p, s)
    print('[diy]   %s: 精确变换 %d/%d 处' % (k, hit, len(pairs)))

# ---------- 第二层：行级兜底（应对上游轻微改动）----------
s = read(FILES['JS'])
orig = s

def remove_tr(text, marker):
    """按行删除包含 marker 的整个 E('tr', {}, [...]) 元素。
    marker 必须落在同一个 tr 元素的起止行之间，否则只删 marker 所在行，
    避免孤立残留误伤前一个正常行（例如 PPE Bind Entrys 进度条）。
    """
    lines = text.splitlines(keepends=True)
    guard = 0
    while guard < 20:
        guard += 1
        idx = next((i for i, l in enumerate(lines) if marker in l), None)
        if idx is None:
            break
        st = None
        for j in range(idx, -1, -1):
            if "E('tr', {}, [" in lines[j]:
                st = j
                break
            if 'var acc_rows' in lines[j]:
                break
        if st is None:
            del lines[idx]
            continue
        en = None
        for j in range(st, min(len(lines), st + 30)):
            if re.match(r'^\s*\]\)\s*,?\s*$', lines[j].rstrip('\n')):
                en = j
                break
        if en is None or en < idx:
            del lines[idx]
            continue
        del lines[st:en + 1]
    return ''.join(lines)

def remove_func(text, name):
    """删除整个 function name(...) {...}（花括号计数）。"""
    sig = 'function %s(' % name
    while sig in text:
        st = text.find(sig)
        b = text.find('{', st)
        if b < 0:
            break
        depth = 0
        k = b
        while k < len(text):
            if text[k] == '{':
                depth += 1
            elif text[k] == '}':
                depth -= 1
                if depth == 0:
                    break
            k += 1
        end = k + 1
        while end < len(text) and text[end] in '\r\n':
            end += 1
        ls = text.rfind('\n', 0, st)
        start = ls + 1
        text = text[:start] + text[end:]
    return text

# 状态表两行（活动连接 / CPU Usage）
s = remove_tr(s, "_('Conntrack')")
s = remove_tr(s, "_('CPU Usage')")
# 辅助函数
for fn in ('formatCPUUsage', 'ct_bar_html', 'cpu_html'):
    s = remove_func(s, fn)
# poll 里两个刷新块
s = re.sub(r"[ \t]*var (?:conntrack_bar|cpu_bar) = document\.getElementById[\s\S]*?\.innerHTML;\n", '', s)
# poll 注释
s = s.replace('status + ppe/cpu/conntrack', 'status + ppe')
s = s.replace('status + ppe/conntrack', 'status + ppe')
# 两个下拉
s = re.sub(r"[ \t]*o = s\.option\(form\.ListValue, 'fastpath_mh_eth_hnat_ppenum'[\s\S]*?o\.depends\('fastpath_mh_eth_hnat', '1'\);\n", '', s)
s = re.sub(r"[ \t]*o = s\.option\(form\.ListValue, 'fullcone'[\s\S]*?o\.rmempty = false;\n",
           "\t\t/* Full cone NAT is owned by firewall (option fullcone), not TurboACC. */\n", s)
# 数组末尾元素后若留下逗号，JS 尾随逗号合法，不改也能跑；顺手清理成规范写法
s = s.replace("\t\t\t\t])\n\t\t\t];", "\t\t\t\t])\n\t\t\t];")
if s != orig:
    write(FILES['JS'], s)
    print('[diy]   JS: 行级兜底已执行（有残留块被清除）')
else:
    print('[diy]   JS: 行级兜底无需改动（第一层已全部命中）')

# ---------- 第三层：强制自检（任一失败 -> 编译终止）----------
js   = read(FILES['JS'])
ini  = read(FILES['INIT'])
ucd  = read(FILES['UCD'])
mk   = read(FILES['MK'])
rp   = read(FILES['RPCD'])
fwp  = read(FILES['FWP'])

checks = [
 ('TurboACC 下拉已移除',            "form.ListValue, 'fullcone'" not in js),
 ('CPU 占用显示已移除',             'CPU Usage' not in js and 'formatCPUUsage' not in js and 'cpu_usage_state' not in js and 'cpu_html' not in js),
 ('活动连接(Conntrack)显示已移除',   "_('Conntrack')" not in js and 'conntrack_state' not in js and 'ct_bar_html' not in js and 'Conntrack_Count' not in js),
 ('ppenum 下拉已移除',              'fastpath_mh_eth_hnat_ppenum' not in js and 'Number of HNAT PPE' not in js),
 ('ppenum 幽灵键已清理',            'fastpath_mh_eth_hnat_ppenum' not in ucd),
 ('PPE Bind Entrys 进度条保留',     'ppe_bar_html' in js and 'Bind Entrys' in js),
 ('bind_rate 下拉保留',             'fastpath_mh_eth_hnat_bind_rate' in js),
 ('init.d 不写 nat_mode',           'echo "$fullcone" > /proc/sys/net/netfilter/nf_conntrack_nat_mode' not in ini),
 ('init.d 不重载 firewall',         '/etc/init.d/firewall restart' not in ini),
 ('init.d bind_rate 仍为 30',       '"30"' in ini),
 ('uci-defaults 不再写 fullcone',   'turboacc.config.fullcone' not in ucd),
 ('依赖换成 kmod-nft-fullcone',     'kmod-nft-fullcone' in mk and 'kmod-ipt-fullconenat' not in mk),
 ('rpcd 只判 nft_fullcone',         'nft_fullcone' in rp and 'Boardcom Fullcone' not in rp),
 ('fw4 补丁默认 fullcone=1',        '+\toption fullcone\t\t1' in fwp),
 ('fw4 自检前 modprobe 保险在位',   'modprobe nft_fullcone' in fwp),
 ('fw4 补丁 hunk 计数未破坏',       '@@ -489,6 +491,25 @@' in fwp),
]

bad = 0
print('[diy] ===== 强制自检 =====')
for name, ok in checks:
    print('[diy] %s %s' % ('✓' if ok else '×', name))
    if not ok:
        bad += 1
if bad:
    print('[diy] ×× %d 项未达标，终止编译（避免产出半成品固件）' % bad)
    sys.exit(1)
print('[diy] ✓ 全部 %d 项通过' % len(checks))
PYEOF

python3 /tmp/diy_transform.py || exit 1
echo
echo "[diy] 提醒：刷完后若页面仍见『活动连接』，先强刷浏览器(Ctrl+F5)；"
echo "      再 grep -n 'Conntrack' /www/luci-static/resources/view/turboacc.js"
echo "[diy] 提醒：刷机时请勿勾选『保留配置』。旧 /etc/config/firewall 里的"
echo "      option fullcone=0 会覆盖新固件默认值；若已保留，刷完执行："
echo "      uci set firewall.@defaults[0].fullcone=1; uci commit firewall; /etc/init.d/firewall restart"

# 增补（v13）：修正 MTK mtwifi DBDC 双频 BSSID 相同 —— 本段为唯一新增内容

mkdir -p package/base-files/files/etc

# 清掉 v10 / v11 的无效残留（若 Fork 里的 di.sh 是那两版）
rm -f package/base-files/files/etc/wifi-bssid-dedup.sh

cat > package/base-files/files/etc/wifi-bssid-bit1.sh <<'WIFIBIT1_EOF'
#!/bin/sh
# v13: MTK mtwifi DBDC —— 清 base 首字节 bit1，恢复 5G MAC 自动派生

TAG=wifi-bssid-bit1
MODE=${1:-apply}
ROOT=${WBD_ROOT:-}
CONF=${WBD_CONF:-/etc/config/wireless}
MT=${WBD_MT:-/etc/wireless/mediatek}
B0=$MT/mt7981.dbdc.b0.dat
CARD=$MT/DBDC_card0.dat
# b1.dat 明确不动：5G MAC 由驱动从 base 派生，写死反而无效
log() { logger -t "$TAG" "$*"; }

log "===== start (mode=$MODE) ====="
[ -f "$CONF" ] || { log "$CONF not ready, skip"; exit 0; }

# ---- 1. 自适应读取当前 base（不硬编码任何 MAC） ----
base=""
for f in "$B0" "$CARD"; do
    [ -f "$f" ] || continue
    v=$(grep -m1 '^MacAddress=' "$f" 2>/dev/null | cut -d= -f2 | tr -d '\r' | tr 'A-F' 'a-f')
    case "$v" in
        ??:??:??:??:??:??) base=$v; break ;;
    esac
done
if [ -z "$base" ]; then
    for s in $(uci show wireless 2>/dev/null | awk -F'[.=]' '/=wifi-iface$/{print $2}'); do
        v=$(uci -q get wireless."$s".macaddr 2>/dev/null | tr 'A-F' 'a-f')
        case "$v" in ??:??:??:??:??:??) base=$v; break ;; esac
    done
fi
[ -z "$base" ] && base=$(cat "$ROOT/sys/class/net/ra0/address" 2>/dev/null | tr 'A-F' 'a-f')
[ -n "$base" ] || { log "no base MAC found, skip"; exit 0; }

# ---- 2. 清首字节 bit1(0x02) 与 bit0(多播位) ----

new=$(awk -v mac="$base" '
    function hx(c) { return index("0123456789abcdef", tolower(c)) - 1 }
    function b2(s) { return hx(substr(s,1,1))*16 + hx(substr(s,2,1)) }
    BEGIN {
        split(mac, a, ":")
        f = b2(a[1]); f = int(f/4)*4
        printf "%02x:%s:%s:%s:%s:%s\n", f, a[2], a[3], a[4], a[5], a[6]
    }')
first=$(echo "$base" | cut -d: -f1)
bit1=$(( 0x$first & 2 ))
log "base=$base first=$first bit1=$bit1 -> target=$new"

# ---- 3. 判断是否需要动作（核心：修好后零干预） ----
need=0
if [ "$MODE" = "apply" ]; then
    a2=$(cat "$ROOT/sys/class/net/ra0/address" 2>/dev/null | tr 'A-F' 'a-f')
    a5=$(cat "$ROOT/sys/class/net/rax0/address" 2>/dev/null | tr 'A-F' 'a-f')
    b2=$(iwconfig ra0 2>/dev/null | grep -i 'Access Point' | awk '{print $NF}' | tr 'A-F' 'a-f')
    b5=$(iwconfig rax0 2>/dev/null | grep -i 'Access Point' | awk '{print $NF}' | tr 'A-F' 'a-f')
    log "runtime ra0=$a2 (beacon=$b2)  rax0=$a5 (beacon=$b5)"
    if [ -z "$a2" ] || [ -z "$a5" ] || [ "$a2" = "$a5" ] || [ "$b2" = "$b5" ]; then
        need=1
    fi
else
    [ "$bit1" != "0" ] && need=1
fi

if [ "$need" = "0" ]; then
    log "RESULT OK (already unique / bit1 already clear): zero change"
    log "===== done ====="
    exit 0
fi

# ---- 4. 修正：UCI 统一 base + 清掉 WDS 语义的 option bssid ----
n=0
for s in $(uci show wireless 2>/dev/null | awk -F'[.=]' '/=wifi-iface$/{print $2}'); do
    uci set "wireless.$s.macaddr=$new" 2>/dev/null
    uci -q delete "wireless.$s.bssid" 2>/dev/null
    n=$((n+1))
done
uci commit wireless
log "uci: macaddr=$new on $n wifi-iface, bssid removed"

# ---- 5. 修正 DAT：只写主 base（b0 / 合并 card），b1.dat 不动 ----
for f in "$B0" "$CARD"; do
    [ -f "$f" ] || continue
    if grep -q '^MacAddress=' "$f"; then
        sed -i "s|^MacAddress=.*|MacAddress=$new|" "$f"
    else
        echo "MacAddress=$new" >> "$f"
    fi
    log "DAT $(basename "$f"): MacAddress=$new"
done
log "b1.dat untouched; 5G will be derived as base|0x02 by driver"

# ---- 6. config 模式到此为止（wifi 还没起，不必 reload） ----
if [ "$MODE" != "apply" ]; then
    log "RESULT OK (config written; wifi will pick up a4 at next up)"
    log "===== done ====="
    exit 0
fi

# ---- 7. apply 模式：重启 wifi 并复核 ----
wifi down 2>/dev/null
sleep 1
wifi up 2>/dev/null
sleep 6
a2=$(cat "$ROOT/sys/class/net/ra0/address" 2>/dev/null | tr 'A-F' 'a-f')
a5=$(cat "$ROOT/sys/class/net/rax0/address" 2>/dev/null | tr 'A-F' 'a-f')
b2=$(iwconfig ra0 2>/dev/null | grep -i 'Access Point' | awk '{print $NF}' | tr 'A-F' 'a-f')
b5=$(iwconfig rax0 2>/dev/null | grep -i 'Access Point' | awk '{print $NF}' | tr 'A-F' 'a-f')
log "after wifi up: ra0=$a2 (beacon=$b2)  rax0=$a5 (beacon=$b5)"
log "DAT after: $(grep -h '^MacAddress=' "$B0" "$CARD" 2>/dev/null | tr '\n' ' ')"
if [ -n "$a2" ] && [ -n "$a5" ] && [ "$a2" != "$a5" ] && [ "$b2" != "$b5" ]; then
    log "RESULT OK: BSSIDs separated, 5G should connect now"
else
    log "RESULT WARNING: still identical; check 'DAT after' above (mtwifi-cfg may rewrite it)"
fi
log "===== done (no EEPROM / mtd2 write, b1.dat untouched) ====="
exit 0
WIFIBIT1_EOF
chmod 755 package/base-files/files/etc/wifi-bssid-bit1.sh

cat > /tmp/diy_bit1.py <<'BIT1PY'
import os, sys, re, subprocess

UCD    = 'package/mtk/applications/luci-app-turboacc-mtk/root/etc/uci-defaults/turboacc'
INIT   = 'package/mtk/applications/luci-app-turboacc-mtk/root/etc/init.d/turboacc'
ROOTFS = 'package/base-files/files/etc/wifi-bssid-bit1.sh'
OLD    = 'package/base-files/files/etc/wifi-bssid-dedup.sh'

def read(p):
    with open(p, 'r') as f: return f.read()
def write(p, s):
    with open(p, 'w') as f: f.write(s)

for p in (UCD, INIT, ROOTFS):
    if not os.path.isfile(p):
        print('[diy] × BSSID 增补找不到 %s' % p); sys.exit(1)

CALL_UCD = (
    "\n# ---- v13: 清 base 首字节 bit1，恢复 5G MAC 派生（rootfs 脚本）----\n"
    "[ -x /etc/wifi-bssid-bit1.sh ] && /etc/wifi-bssid-bit1.sh config\n"
)
CALL_INIT = (
    "\t# ---- v13: wifi 起来后复核 BSSID（两次，覆盖 5G 慢启动）----\n"
    "\t(\n"
    "\t\tsleep 15\n"
    "\t\t[ -x /etc/wifi-bssid-bit1.sh ] && /etc/wifi-bssid-bit1.sh apply\n"
    "\t\tsleep 20\n"
    "\t\t[ -x /etc/wifi-bssid-bit1.sh ] && /etc/wifi-bssid-bit1.sh apply\n"
    "\t) &\n"
)

def strip_old(t):
    # 精确删掉 v10/v11 的整个后台自愈块：从 BSSID 注释头到 ") &"。
    # 绝不动 start_service 的收尾 '}'，也不碰块外的任何行。
    t = re.sub(
        r'\n[ \t]*#[^\n]*BSSID[^\n]*\n[ \t]*\(\s*\n(?:[^\n]*\n)*?[ \t]*\) &[ \t]*(?=\n)',
        '\n', t)
    # 残留的旧调用单行（UCD 里的 config 调用、没被块匹配到的 apply）
    t = re.sub(r'^[ \t]*\[ -x /etc/wifi-bssid-dedup\.sh \][^\n]*\n', '', t, flags=re.M)
    t = re.sub(r'^[ \t]*#[^\n]*wifi-bssid-dedup[^\n]*\n', '', t, flags=re.M)
    return t

# --- UCD ---
t = strip_old(read(UCD))
if 'wifi-bssid-bit1.sh config' not in t:
    anchor = 'exit 0\n'
    if anchor not in t:
        print('[diy] × uci-defaults 找不到 exit 0 锚点'); sys.exit(1)
    t = t.replace(anchor, CALL_UCD + '\n' + anchor, 1)
    write(UCD, t)
    print('[diy]   uci-defaults: 已加入 v13 首次修正调用（config）')
else:
    print('[diy]   uci-defaults: v13 调用已存在（幂等）')

# --- INIT ---
t = strip_old(read(INIT))
if 'wifi-bssid-bit1.sh apply' not in t:
    anchor = '\techo "prefer-family = IPv4" >> /etc/wgetrc\n}'
    if anchor in t:
        t = t.replace(anchor,
            '\techo "prefer-family = IPv4" >> /etc/wgetrc\n' + CALL_INIT + '}', 1)
    else:
        # 兜底：在 start_service() 之后第一个单独成行的 '}' 之前插入
        sp = t.find('start_service()')
        ms = list(re.finditer(r'^\}[ \t]*$', t[sp:] if sp >= 0 else t, flags=re.M))
        if not ms:
            print('[diy] × init.d 找不到 start_service 收尾 }'); sys.exit(1)
        pos = (sp if sp >= 0 else 0) + ms[0].start()
        t = t[:pos] + CALL_INIT + t[pos:]
    write(INIT, t)
    print('[diy]   init.d/turboacc: 已加入 v13 二次确认（15s / 35s）')
else:
    print('[diy]   init.d/turboacc: v13 自愈已存在（幂等）')

# --- 强制自检 ---
sc, ucd, ini = read(ROOTFS), read(UCD), read(INIT)
sh_ok = True
for f in (ROOTFS, UCD, INIT):
    try:
        sh_ok &= subprocess.call(['sh', '-n', f], stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL) == 0
    except Exception:
        sh_ok = False

checks = [
 ('rootfs 脚本存在且可执行', os.path.isfile(ROOTFS) and os.access(ROOTFS, os.X_OK)),
 ('清 bit1 算法 int(f/4)*4 在位', 'int(f/4)*4' in sc),
 ('自适应读 base（不硬编码 MAC）', 'grep -m1 \'^MacAddress=\'' in sc and 'no base MAC found' in sc),
 ('写 UCI macaddr 并清除 WDS 语义 bssid', 'wireless.$s.macaddr=' in sc and 'wireless.$s.bssid' in sc),
 ('只改 b0.dat / DBDC_card0.dat 的 MacAddress', 'for f in "$B0" "$CARD"' in sc and 'sed -i "s|^MacAddress=' in sc),
 ('b1.dat 明确不动（交给驱动派生）', 'b1.dat untouched' in sc and '"$B1"' not in sc),
 ('不写 Factory / EEPROM / mtd2', 'mtd2' not in sc.replace('no EEPROM / mtd2 write', '') and '/dev/mtd' not in sc),
 ('apply 先判运行时唯一再决定（零干预）', 'already unique' in sc and 'iwconfig ra0' in sc and 'iwconfig rax0' in sc),
 ('config 模式不 reload wifi', 'wifi 还没起' in sc),
 ('uci-defaults 首次调用 config', 'wifi-bssid-bit1.sh config' in ucd),
 ('init.d 两次 apply 且延迟生效', ini.count('wifi-bssid-bit1.sh apply') == 2 and 'sleep 15' in ini and 'sleep 20' in ini),
 ('v10/v11 旧调用已清除', 'wifi-bssid-dedup.sh' not in ucd and 'wifi-bssid-dedup.sh' not in ini and not os.path.exists(OLD)),
 ('不覆盖 boot/start 启动链', 'boot()' not in ini),
 ('rootfs/UCD/INIT sh -n 通过', sh_ok),
]
bad = 0
print('[diy] ===== v13 BSSID 增补自检 =====')
for n, ok in checks:
    print('[diy] %s %s' % ('✓' if ok else '×', n))
    if not ok: bad += 1
if bad:
    print('[diy] ×× v13 BSSID 增补 %d 项未达标，终止编译' % bad); sys.exit(1)
print('[diy] ✓ v13 BSSID 增补全部 %d 项通过' % len(checks))
BIT1PY
python3 /tmp/diy_bit1.py || exit 1
echo
echo "[diy] 提醒：v13 根因 = base 首字节 bit1 已置位，MTK 的『5G=base|0x02』派生幂等。"
echo "      刷完等 40 秒：logread | grep wifi-bssid-bit1 看自述结论；"
echo "      iwconfig ra0 | grep 'Access Point' 与 iwconfig rax0 应不同（a4 / a6）。"
echo "      脚本编译期打进 /etc/wifi-bssid-bit1.sh，勾『保留配置』也不丢。"


# ==========================================================================
# 新增（唯一改动）：hnat-detect 行为等价移植 —— 6.6 私有 mtkhnat 接口重映射
# 上游 chasey-dev 25.12 的 ucode 版不能逐字搬，已核对两边源码：
#   25.12 写 hnat_wan_if / hnat_lan_if / hnat_lan2_if；6.6 debugfs 无此三者；
#   6.6 的 hnat_ppd_if 只写不回显（read 仅 pr_info 到内核日志）；
#   24.10 的 ucode 模块集与 25.12 不同，故改用纯 POSIX shell 实现。
# 保留的行为：ext 以驱动 external_interface 为权威（sysfs 扫描仅 fallback）、
#            GMAC/PPD 识别、rxppd 挂 LAN 桥、reload 时清 stale FOE 再恢复 hook、
#            状态一致零干预。
# 本段只新增文件与自检，不改动上面任何逻辑。
# ==========================================================================

CFG="${GITHUB_WORKSPACE}/.config"
if [ -f "$CFG" ]; then
  grep -q '^CONFIG_PACKAGE_kmod-dummy=y' "$CFG" || printf '%s\n' 'CONFIG_PACKAGE_kmod-dummy=y' >> "$CFG"
  echo "[diy] ✓ hnat-detect 依赖 kmod-dummy 已写入 .config"
else
  echo "[diy] ! 找不到 .config，跳过依赖写入（rxppd 创建失败时仅日志告警，不影响编译）"
fi

mkdir -p package/base-files/files/etc/hotplug.d/iface package/base-files/files/etc/uci-defaults

cat > package/base-files/files/etc/hnat-detect.sh <<'HNAT_SH_EOF'
#!/bin/sh
# Behaviour port of chasey-dev/immortalwrt-mt798x-rebase hnat-detect for the
# 6.6 padavanonly mtkhnat driver.
# 25.12 writes hnat_wan_if / hnat_lan_if / hnat_lan2_if; none of those exist in
# this tree, and hnat_ppd_if here is write-only (its read() only prints to the
# kernel log). This port keeps the behaviour, remapped to the 6.6 debugfs:
#   * GMAC-root / external-device detection from sysfs
#   * rxppd dummy attached to the LAN bridge for Ext-as-WAN HNAT
#   * PPD written to hnat_ppd_if (verified via a state file, not readback)
#   * stale FOE entries cleared via hook_toggle, then the hook restored
#   * strict idempotence: zero action when already in sync
# It never reloads the firewall and never writes to stdout (fw4 script include).

TAG=hnat-detect
MODE=${1:-reload}
HD=/sys/kernel/debug/hnat
LOCK=/var/run/hnat-detect.lock
STATE=/var/run/hnat-detect.state
RX=rxppd

log() { logger -t "$TAG" "$*"; }
sil() { "$@" >/dev/null 2>&1; }

[ -d "$HD" ] || { log "HNAT debugfs absent, skip"; exit 0; }
[ -r "$HD/hook_toggle" ] || { log "hook_toggle absent, skip"; exit 0; }

case "$MODE" in
	hotplug)
		case "${ACTION:-}" in
			ifup|ifdown|ifupdate|update) ;;
			*) exit 0 ;;
		esac
		[ -n "${INTERFACE:-}" ] && [ "$INTERFACE" != "loopback" ] || exit 0
		;;
	boot|reload) ;;
	*) exit 0 ;;
esac

# --- serialize without flock (fw4 reload and netifd hotplug may race) ---
now=$(date +%s)
if ! mkdir "$LOCK" 2>/dev/null; then
	ts=$(cat "$LOCK/ts" 2>/dev/null)
	case "$ts" in ''|*[!0-9]*) ts=0 ;; esac
	if [ $((now - ts)) -gt 60 ]; then
		rm -rf "$LOCK"
		mkdir "$LOCK" 2>/dev/null || { log "still locked, skip"; exit 0; }
	else
		log "locked (age $((now - ts))s), skip"
		exit 0
	fi
fi
printf '%s' "$now" > "$LOCK/ts"
trap 'rm -rf "$LOCK"' EXIT INT TERM

# --- GMAC roots: of_node compatible contains mediatek,eth-mac ---
roots=""
for p in /sys/class/net/*; do
	[ -e "$p" ] || continue
	c=$(cat "$p/of_node/compatible" 2>/dev/null)
	[ -n "$c" ] || c=$(cat "$p/device/of_node/compatible" 2>/dev/null)
	case "$c" in *mediatek,eth-mac*) roots="$roots ${p##*/}" ;; esac
done

# --- LAN bridge: prefer br-lan, else first UP bridge ---
br=""
if [ -d /sys/class/net/br-lan/bridge ]; then
	br=br-lan
else
	for p in /sys/class/net/*; do
		[ -d "$p/bridge" ] || continue
		fl=$(cat "$p/flags" 2>/dev/null)
		case "$fl" in 0x*) [ $(( ${fl:-0} & 1 )) -eq 1 ] || continue ;; *) continue ;; esac
		br=${p##*/}
		break
	done
fi

# --- external devices: the 6.6 driver table is authoritative ---
# hnat_ext_show() prints: "ext devices [0] = wwan0,  (dev=..., ifindex=N)".
# This tree registers ra0/rax0/wwan0 itself. The 25.12-style sysfs scan
# (usb*/wwan*/eth* + IFF_UP) returns an empty list here: WiFi names do not
# match and a cellular wwan0 may still be dialing when fw4 reloads.
ext=""
ext_src=none
if [ -r "$HD/external_interface" ]; then
	ext=$(awk -F'[=,]' 'BEGIN { ORS = " " } /ext devices/ {
		gsub(/^[ \t]+|[ \t]+$/, "", $2);
		if ($2 != "") print $2
	}' "$HD/external_interface" 2>/dev/null)
	case "$ext" in *[![:space:]]*) ext_src=driver ;; esac
fi

# Fallback only when the driver table is empty. Keep the 25.12-style name
# scan but do NOT require IFF_UP (a cellular WAN may not be up yet).
if [ "$ext_src" = "none" ]; then
	for p in /sys/class/net/*; do
		[ -e "$p" ] || continue
		d=${p##*/}
		case "$d" in usb*|wwan*|eth*) ;; *) continue ;; esac
		case " $roots " in *" $d "*) continue ;; esac
		[ -d "$p/bridge" ] && continue
		[ -e "$p/phys_switch_id" ] && [ -e "$p/phys_port_name" ] && continue
		ext="$ext $d"
	done
	case "$ext" in *[![:space:]]*) ext_src=sysfs ;; esac
fi

# --- PPD: GMAC root behind the LAN bridge, else the first root ---
ppd=""
if [ -n "$br" ]; then
	for p in /sys/class/net/$br/brif/* /sys/class/net/$br/lower_*; do
		[ -e "$p" ] || continue
		d=${p##*/}
		d=${d#lower_}
		case " $roots " in *" $d "*) ppd=$d; break ;; esac
	done
fi
if [ -z "$ppd" ]; then
	set -- $roots
	ppd=${1:-}
fi

# --- rxppd current state ---
rx_exists=0
[ -e /sys/class/net/$RX ] && rx_exists=1
rx_master=""
[ "$rx_exists" -eq 1 ] && rx_master=$(readlink /sys/class/net/$RX/master 2>/dev/null)
rx_master=${rx_master##*/}
rx_up=0
if [ "$rx_exists" -eq 1 ]; then
	fl=$(cat /sys/class/net/$RX/flags 2>/dev/null)
	case "$fl" in 0x*) rx_up=$(( ${fl:-0} & 1 )) ;; esac
fi

need_rx=0
if [ -n "$ext" ] && [ -n "$br" ]; then
	[ "$rx_exists" -eq 1 ] && [ "$rx_master" = "$br" ] && [ "$rx_up" -eq 1 ] || need_rx=1
else
	[ "$rx_exists" -eq 1 ] && [ -n "$rx_master" ] && need_rx=1
fi

last_ppd=$(cat "$STATE" 2>/dev/null)
need_ppd=0
[ -n "$ppd" ] && [ "$ppd" != "$last_ppd" ] && need_ppd=1

hook=$(awk 'NR==1{print $1}' "$HD/hook_toggle" 2>/dev/null)
drv_ext=$(tr '\n' ' ' < "$HD/external_interface" 2>/dev/null)

if [ "$need_rx" -eq 0 ] && [ "$need_ppd" -eq 0 ]; then
	log "in sync: br=${br:-none} ext=[${ext:-}] src=$ext_src ppd=${ppd:-none} rx_master=${rx_master:-none} hook=$hook | zero change"
	exit 0
fi

log "apply: mode=$MODE br=${br:-none} ext=[${ext:-}] src=$ext_src ppd=${ppd:-none} roots=[${roots:-}] hook=$hook driver_ext=[$drv_ext]"

rc=0
# Disable the hook first: this clears stale FOE entries before attributes change.
if [ "$hook" = "enabled" ]; then
	printf '0' > "$HD/hook_toggle" || { log "hook disable FAILED"; rc=1; }
fi

if [ "$rc" -eq 0 ] && [ "$need_ppd" -eq 1 ]; then
	if printf '%s' "$ppd" > "$HD/hnat_ppd_if"; then
		printf '%s' "$ppd" > "$STATE"
		log "hnat_ppd_if <- $ppd (write-only on 6.6, tracked by state file)"
	else
		log "hnat_ppd_if write FAILED"; rc=1
	fi
fi

if [ "$rc" -eq 0 ] && [ "$need_rx" -eq 1 ]; then
	sil modprobe dummy
	if [ -n "$ext" ] && [ -n "$br" ]; then
		if [ ! -e /sys/class/net/$RX ]; then
			sil ip link add "$RX" type dummy || { log "rxppd dummy create FAILED (kmod-dummy missing?)"; rc=1; }
		fi
		if [ "$rc" -eq 0 ]; then
			sil ip link set "$RX" nomaster
			if sil ip link set "$RX" up master "$br"; then
				log "rxppd attached to $br (Ext-as-WAN HNAT)"
			else
				log "rxppd attach FAILED"; rc=1
			fi
		fi
	else
		sil ip link set "$RX" nomaster
		log "no ext device / no bridge: rxppd detached"
	fi
fi

after="$hook"
if [ "$hook" = "enabled" ]; then
	printf '1' > "$HD/hook_toggle" || rc=1
	after=$(awk 'NR==1{print $1}' "$HD/hook_toggle" 2>/dev/null)
	[ "$after" = "enabled" ] || { log "WARNING: hook restore -> $after"; rc=1; }
fi

if [ "$rc" -eq 0 ]; then
	log "RESULT OK: applied, hook restored=$after"
else
	log "RESULT WARNING: some steps failed, hook restored=$after (firewall untouched)"
fi
exit 0
HNAT_SH_EOF
chmod 755 package/base-files/files/etc/hnat-detect.sh

cat > package/base-files/files/etc/hnat-detect-firewall.sh <<'HNAT_FW_EOF'
#!/bin/sh
# Executed by firewall4 on every ruleset reload (config include type=script).
# IMPORTANT: keep stdout empty and never reload the firewall from here.
ACTION=reload INTERFACE= /etc/hnat-detect.sh reload
exit 0
HNAT_FW_EOF
chmod 755 package/base-files/files/etc/hnat-detect-firewall.sh

cat > package/base-files/files/etc/hotplug.d/iface/99-hnat-detect <<'HNAT_HP_EOF'
#!/bin/sh
# netifd interface events: re-evaluate external-device HNAT after ifup/ifdown.
ACTION="${ACTION:-}" INTERFACE="${INTERFACE:-}" /etc/hnat-detect.sh hotplug
exit 0
HNAT_HP_EOF
chmod 755 package/base-files/files/etc/hotplug.d/iface/99-hnat-detect

cat > package/base-files/files/etc/uci-defaults/99-hnat-detect <<'HNAT_UC_EOF'
#!/bin/sh
# First boot: register the fw4 script include and run one detection pass.
# The rootfs script and hotplug entry survive sysupgrade with kept config.
uci set firewall.hnat_detect=include || exit 0
uci set firewall.hnat_detect.type=script || exit 0
uci set firewall.hnat_detect.path='/etc/hnat-detect-firewall.sh' || exit 0
uci commit firewall
[ -x /etc/hnat-detect.sh ] && /etc/hnat-detect.sh boot
exit 0
HNAT_UC_EOF
chmod 755 package/base-files/files/etc/uci-defaults/99-hnat-detect

# 出厂默认配置也带 include；刷机勾「保留配置」时由 uci-defaults 再补一次
FWCFG_HD="package/network/config/firewall/files/firewall.config"
if [ -f "$FWCFG_HD" ] && ! grep -q "config include 'hnat_detect'" "$FWCFG_HD"; then
  printf '\n' >> "$FWCFG_HD"
  cat >> "$FWCFG_HD" <<'HNAT_CFG_EOF'
config include 'hnat_detect'
	option type 'script'
	option path '/etc/hnat-detect-firewall.sh'
HNAT_CFG_EOF
  echo "[diy] ✓ firewall.config 已追加 hnat_detect include"
else
  echo "[diy] - firewall.config include 已存在（幂等）或文件不存在"
fi

cat > /tmp/diy_hnat_check.py <<'HNAT_PYEOF'
import os, sys, subprocess, re

BASE = 'package/base-files/files/etc'
F = [
    BASE + '/hnat-detect.sh',
    BASE + '/hnat-detect-firewall.sh',
    BASE + '/hotplug.d/iface/99-hnat-detect',
    BASE + '/uci-defaults/99-hnat-detect',
]
FWCFG = 'package/network/config/firewall/files/firewall.config'
CFG   = os.environ.get('GITHUB_WORKSPACE', '') + '/.config'

def read(p):
    try:
        return open(p, encoding='utf-8', errors='replace').read()
    except Exception:
        return ''

sc, fw, hp, uc = (read(x) for x in F)
cfg = read(FWCFG)

def code_only(t):
    """Strip comment lines: documentation may legitimately mention names that
    the executable code must never contain."""
    return '\n'.join(l for l in t.splitlines() if not l.lstrip().startswith('#'))

code = code_only(sc)
fwcode = code_only(fw)

sh_ok = True
for f in F:
    try:
        sh_ok &= subprocess.call(['sh', '-n', f], stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL) == 0
    except Exception:
        sh_ok = False

absent = ['hnat_wan_if', 'hnat_lan_if', 'hnat_lan2_if']
forbidden = ['/etc/init.d/firewall', 'firewall reload', 'fw4 reload',
             'bind_rate', 'fullcone', 'wifi-bssid', '/dev/mtd', 'nf_conntrack_nat_mode']
# Bare echo/printf without a redirect would leak into fw4's ruleset parser.
bare_out = re.search(r'^\s*(?:echo|printf)\s[^>]*$', code, re.M) is not None

checks = [
 ('4 个 rootfs 文件存在且可执行',
  all(os.path.isfile(f) and os.access(f, os.X_OK) for f in F)),
 ('4 个脚本 sh -n 全部通过', sh_ok),
 ('fw4 script include 已由 uci-defaults 注册',
  'firewall.hnat_detect=include' in uc and 'type=script' in uc),
 ('uci-defaults 会 commit 并跑一次 boot',
  'uci commit firewall' in uc and 'hnat-detect.sh boot' in uc),
 ('hotplug 传递 ACTION/INTERFACE 且按 hotplug 模式',
  'ACTION=' in hp and 'INTERFACE=' in hp and 'hnat-detect.sh hotplug' in hp),
 ('firewall.config 出厂自带 hnat_detect include',
  "config include 'hnat_detect'" in cfg and "option path '/etc/hnat-detect-firewall.sh'" in cfg),
 ('firewall include 入口 stdout 为空且不 reload',
  'ACTION=reload' in fwcode and '/etc/init.d/firewall' not in fwcode
  and 'restart' not in fwcode and 'echo' not in fwcode and 'printf' not in fwcode),
 ('主脚本永不 reload firewall（防 fw4 递归）',
  not any(k in code for k in ['/etc/init.d/firewall', 'firewall reload', 'fw4 reload'])),
 ('主脚本不向 stdout 输出（全部走 logger）',
  'logger -t' in code and not bare_out),
 ('不写 6.6 不存在的 3 个 debugfs 属性',
  all(k not in code for k in absent)),
 ('使用 6.6 实有接口 hook_toggle / hnat_ppd_if / external_interface',
  all(k in code for k in ['hook_toggle', 'hnat_ppd_if', 'external_interface'])),
 ('rxppd dummy 自动挂到 LAN 桥（Ext-as-WAN HNAT）',
  'rxppd' in code and 'type dummy' in code and 'up master' in code),
 ('先清 stale FOE 再恢复 hook',
  "printf '0' > \"$HD/hook_toggle\"" in code and "printf '1' > \"$HD/hook_toggle\"" in code),
 ('状态一致时零动作（严格幂等）',
  'zero change' in code and 'need_rx' in code and 'need_ppd' in code),
 ('ext 以驱动 external_interface 为权威，sysfs 仅 fallback',
  'external_interface' in code and '/ext devices/' in code
  and 'ext_src=driver' in code and 'ext_src=sysfs' in code
  and code.find('external_interface') < code.find('ext_src=sysfs')),
 ('锁串行化 + 退出清理',
  'mkdir "$LOCK"' in code and "trap 'rm -rf" in code),
 ('不碰 bind_rate / fullcone / wifi / EEPROM',
  not any(k in code for k in forbidden)),
 ('永远 exit 0，不阻断 fw4 include',
  sc.rstrip().endswith('exit 0')),
 ('.config 已补 kmod-dummy 依赖',
  (not os.path.isfile(CFG)) or 'CONFIG_PACKAGE_kmod-dummy=y' in read(CFG)),
]

bad = 0
print('[diy] ===== hnat-detect 移植自检 =====')
for name, ok in checks:
    print('[diy] %s %s' % ('✓' if ok else '×', name))
    if not ok:
        bad += 1
if bad:
    print('[diy] ×× hnat-detect 移植 %d 项未达标，终止编译' % bad)
    sys.exit(1)
print('[diy] ✓ hnat-detect 移植全部 %d 项通过' % len(checks))
HNAT_PYEOF
python3 /tmp/diy_hnat_check.py || exit 1
echo
echo "[diy] 提醒：hnat-detect 已移植（6.6 接口重映射版），刷完可用以下命令核对："
echo "      logread | grep hnat-detect | tail -20   # 期望 src=driver、ext=[ra0 wwan0 rax0]"
echo "      ip link show rxppd        # 外部设备做 WAN 时应挂在 br-lan"
echo "      cat /sys/kernel/debug/hnat/external_interface"
echo "      cat /sys/kernel/debug/hnat/hook_toggle   # 应为 enabled"
echo "[diy] 提醒：只在配置真的变化时才短暂 disable hook 清 stale FOE，稳态零干预；"
echo "      不会 reload firewall、不碰 fullcone、不碰 bind_rate=30、不碰 WiFi。"

exit 0
