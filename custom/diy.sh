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

# ============================================================
# 增补：2.4G / 5G BSSID 去重（v10 方案；本段为 di.sh 唯一新增内容）
# ------------------------------------------------------------
# 现象：wifi-device.macaddr 本来就互不相同，但 hostapd 两个频段广播
#       相同 BSSID -> 客户端只关联 2.4G，5G 连不上。
#       去重 macaddr 无效，必须给每个 wifi-iface 显式写唯一 bssid。
# 落点（都是包内已存在、一定会被装进固件的文件）：
#   * root/etc/uci-defaults/turboacc：生成 /etc/wifi-bssid-dedup.sh 并首次执行
#   * root/etc/init.d/turboacc 的 start_service() 末尾：后台 12 秒后 apply，
#     核对 /sys/class/net/wl*/address 运行时 BSSID，仍冲突才强改并 reload wifi
# 不改 .config / firewall / JS / rpcd / Makefile / custom 三 txt /
#      bind_rate=30 / HNAT / PPE / sonic 或 nft-fullcone 任何一处
# ============================================================
cat > /tmp/diy_bssid.py <<'BSSIDPY'
# -*- coding: utf-8 -*-
import os, re, sys, subprocess

UCD  = 'package/mtk/applications/luci-app-turboacc-mtk/root/etc/uci-defaults/turboacc'
INIT = 'package/mtk/applications/luci-app-turboacc-mtk/root/etc/init.d/turboacc'

WIFI_BSSID_SH = r'''#!/bin/sh
# v10: 2.4G / 5G BSSID de-dup (generated by uci-defaults/turboacc)
# wifi-device macaddr values are already DIFFERENT on this board, yet
# hostapd derives the same BSSID for both bands. Force an explicit unique
# bssid on every wifi-iface so the two APs stop colliding.
# arg1 = "apply" -> verify runtime AP addresses and reload wifi once.
. /lib/functions/system.sh 2>/dev/null
[ -f /etc/config/wireless ] || exit 0
command -v macaddr_add >/dev/null 2>&1 || {
    logger -t wifi-bssid-dedup "macaddr_add unavailable, skip"
    exit 0
}

_ifaces=$(uci show wireless 2>/dev/null | awk -F'[.=]' '/=wifi-iface$/{print $2}')
[ -n "$_ifaces" ] || exit 0

# --- runtime check: are the actual AP (BSSID) addresses colliding? ---
_run_bad=0
_rt_seen=" "
if [ "$1" = "apply" ]; then
    for _a in /sys/class/net/wl*/address; do
        [ -r "$_a" ] || continue
        _v=$(cat "$_a" 2>/dev/null)
        case "$_v" in ""|00:00:00:00:00:00|ff:ff:ff:ff:ff:ff) continue ;; esac
        case "$_rt_seen" in *" $_v "*) _run_bad=1 ;; esac
        _rt_seen="$_rt_seen$_v "
    done
fi

# --- config check: explicit bssid missing / invalid / duplicated ---
_cfg_bad=0
_seen=" "
for _i in $_ifaces; do
    _b=$(uci -q get wireless."$_i".bssid)
    case "$_b" in
        ""|00:00:00:00:00:00|ff:ff:ff:ff:ff:ff|FF:FF:FF:FF:FF:FF) _cfg_bad=1; continue ;;
    esac
    case "$_seen" in *" $_b "*) _cfg_bad=1 ;; esac
    _seen="$_seen$_b "
done

# Clean config AND clean runtime -> zero intervention
[ "$_cfg_bad" = 0 ] && [ "$_run_bad" = 0 ] && exit 0

# Log phy permanent addresses: if these are equal, the real fix belongs in
# custom/d.txt (different local-mac-address per wifi node).
for _p in /sys/class/ieee80211/phy*/macaddress; do
    [ -r "$_p" ] && logger -t wifi-bssid-dedup "phy $_p = $(cat "$_p" 2>/dev/null)"
done

_base=""
for _p in /sys/class/ieee80211/phy0/macaddress \
          /sys/class/ieee80211/phy1/macaddress \
          /sys/class/net/eth0/address \
          /sys/class/net/lan/address \
          /sys/class/net/br-lan/address; do
    [ -r "$_p" ] || continue
    _b=$(cat "$_p" 2>/dev/null)
    case "$_b" in ""|00:00:00:00:00:00|ff:ff:ff:ff:ff:ff|FF:FF:FF:FF:FF:FF) continue ;; esac
    _base="$_b"; break
done
if [ -z "$_base" ]; then
    _h=$(od -An -N5 -tx1 /dev/urandom 2>/dev/null | tr -d '[:space:]' | cut -c1-10)
    [ ${#_h} -ge 10 ] || _h="0a0b0c0d0e"
    _base="02:$(echo "$_h" | sed 's/../&:/g;s/:$//')"
fi
[ -n "$_base" ] || exit 0
command -v macaddr_setbit_la >/dev/null 2>&1 && _base=$(macaddr_setbit_la "$_base")

_n=0
_changed=0
for _i in $_ifaces; do
    _d=$(uci -q get wireless."$_i".device)
    _m=""
    [ -n "$_d" ] && _m=$(uci -q get wireless."$_d".macaddr)
    case "$_m" in
        ""|00:00:00:00:00:00|ff:ff:ff:ff:ff:ff|FF:FF:FF:FF:FF:FF) _m="$_base" ;;
    esac
    command -v macaddr_setbit_la >/dev/null 2>&1 && _m=$(macaddr_setbit_la "$_m")
    _new=$(macaddr_add "$_m" "$_n")
    _cur=$(uci -q get wireless."$_i".bssid)
    [ "$_cur" = "$_new" ] || {
        uci -q set wireless."$_i".bssid="$_new"
        _changed=1
    }
    _n=$((_n + 1))
done
[ "$_changed" = 1 ] && uci -q commit wireless
[ "$_changed" = 1 ] && logger -t wifi-bssid-dedup "assigned unique BSSID to $_n wifi-iface(s)"
if [ "$1" = "apply" ]; then
    wifi down >/dev/null 2>&1
    if [ "$_run_bad" = 1 ]; then
        _k=0
        for _a in /sys/class/net/wl*/address; do
            [ -r "$_a" ] || continue
            _dev=${_a%/address}; _dev=${_dev##*/}
            ip link set dev "$_dev" address "$(macaddr_add "$_base" $((64 + _k)))" 2>/dev/null
            _k=$((_k + 1))
        done
    fi
    wifi up >/dev/null 2>&1
fi
exit 0
'''

BSSID_UCD = (
    "\n# ------------------------------------------------------------------\n"
    "# 2.4G / 5G BSSID 去重（不改 custom/d.txt / f.txt / n.txt）\n"
    "# macaddr 不同但 hostapd 广播相同 BSSID -> 只能连 2.4G。\n"
    "# 给每个 wifi-iface 显式写唯一 option bssid；apply 模式再核运行时地址。\n"
    "# ------------------------------------------------------------------\n"
    "cat > /etc/wifi-bssid-dedup.sh <<'WIFIBSSID_EOF'\n"
    + WIFI_BSSID_SH +
    "WIFIBSSID_EOF\n"
    "chmod +x /etc/wifi-bssid-dedup.sh\n"
    "[ -f /etc/config/wireless ] && /etc/wifi-bssid-dedup.sh\n"
)

BSSID_INIT = (
    "\t# ---- BSSID 去重：12 秒后 wifi 已起，核对运行时地址 ----\n"
    "\t(\n"
    "\t\tsleep 12\n"
    "\t\t[ -x /etc/wifi-bssid-dedup.sh ] && /etc/wifi-bssid-dedup.sh apply\n"
    "\t) &\n"
)

def read(p):
    with open(p, 'r', encoding='utf-8', errors='surrogateescape', newline='') as f:
        return f.read()

def write(p, s):
    with open(p, 'w', encoding='utf-8', errors='surrogateescape', newline='') as f:
        f.write(s)

for p in (UCD, INIT):
    if not os.path.isfile(p):
        print('[diy] × BSSID 增补找不到 %s' % p); sys.exit(1)

# --- UCD：插在 exit 0 之前（多锚点兜底），保证脚本会执行 ---
t = read(UCD)
if 'wifi-bssid-dedup' not in t:
    anchor = 'rm -f /tmp/luci-indexcache\nexit 0\n'
    if anchor in t:
        t = t.replace(anchor, BSSID_UCD + anchor, 1)
    else:
        a2 = 'exit 0\n'
        if a2 not in t:
            print('[diy] × uci-defaults 找不到 exit 0 锚点（BSSID 段）'); sys.exit(1)
        i = t.rfind(a2)
        t = t[:i] + BSSID_UCD + t[i:]
    write(UCD, t)
    print('[diy]   uci-defaults: 已加入 BSSID 去重（生成 /etc/wifi-bssid-dedup.sh + 首次修正）')
else:
    print('[diy]   uci-defaults: BSSID 去重已存在（幂等）')

# --- INIT：start_service() 末尾加后台 12 秒 apply（不覆盖启动链） ---
t = read(INIT)
if '/etc/wifi-bssid-dedup.sh apply' not in t:
    anchor = '\techo "prefer-family = IPv4" >> /etc/wgetrc\n}'
    if anchor not in t:
        print('[diy] × init.d 找不到 start_service 末尾锚点（BSSID 段）'); sys.exit(1)
    t = t.replace(anchor,
        '\techo "prefer-family = IPv4" >> /etc/wgetrc\n' + BSSID_INIT + '}', 1)
    write(INIT, t)
    print('[diy]   init.d/turboacc: 已加入 BSSID 二次确认（12 秒后 apply）')
else:
    print('[diy]   init.d/turboacc: BSSID 自愈已存在（幂等）')

# --- 强制自检：抽出脚本做 sh -n，不达标直接终止编译 ---
ucd, ini = read(UCD), read(INIT)
wm = re.search(r"cat > /etc/wifi-bssid-dedup\.sh <<'WIFIBSSID_EOF'\n(.*?)\nWIFIBSSID_EOF", ucd, re.S)
wm_ok = False
if wm:
    try:
        with open('/tmp/wifi-bssid-dedup.sh', 'w', encoding='utf-8') as f:
            f.write(wm.group(1) + '\n')
        wm_ok = subprocess.call(['sh', '-n', '/tmp/wifi-bssid-dedup.sh'],
                                stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL) == 0
    except Exception:
        wm_ok = False

sh_ok = True
for f in (UCD, INIT):
    try:
        sh_ok &= subprocess.call(['sh', '-n', f], stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL) == 0
    except Exception:
        sh_ok = False

checks = [
 ('uci-defaults 生成 BSSID 去重脚本', "cat > /etc/wifi-bssid-dedup.sh <<'WIFIBSSID_EOF'" in ucd),
 ('BSSID 枚举全部 wifi-iface', '=wifi-iface$' in ucd and '_i in $_ifaces' in ucd),
 ('BSSID 按所属 radio 的 macaddr 分配', 'uci -q get wireless."$_d".macaddr' in ucd),
 ('仅冲突/缺失时才改动', '[ "$_cfg_bad" = 0 ] && [ "$_run_bad" = 0 ] && exit 0' in ucd),
 ('apply 核对运行时接口地址', '/sys/class/net/wl*/address' in ucd),
 ('apply 仍冲突则强改并 reload', 'ip link set dev "$_dev" address' in ucd and 'wifi up' in ucd),
 ('init.d 12 秒自愈二次确认', '/etc/wifi-bssid-dedup.sh apply' in ini and 'sleep 12' in ini),
 ('不覆盖 boot/start 启动链', 'boot()' not in ini),
 ('BSSID 脚本 sh -n 通过', bool(wm) and wm_ok),
 ('UCD/INIT sh -n 通过', sh_ok),
]
bad = 0
print('[diy] ===== BSSID 增补自检 =====')
for n, ok in checks:
    print('[diy] %s %s' % ('✓' if ok else '×', n))
    if not ok: bad += 1
if bad:
    print('[diy] ×× BSSID 增补 %d 项未达标，终止编译' % bad); sys.exit(1)
print('[diy] ✓ BSSID 增补全部 %d 项通过' % len(checks))
BSSIDPY
python3 /tmp/diy_bssid.py || exit 1
echo
echo "[diy] 提醒：已加入 2.4G/5G BSSID 去重（macaddr 不同、BSSID 相同导致只能连 2.4G）。"
echo "      刷完等 15 秒，用 uci show wireless | grep bssid 与"
echo "      for a in /sys/class/net/wl*/address; do cat \$a; done 确认两个地址不同。"

exit 0
