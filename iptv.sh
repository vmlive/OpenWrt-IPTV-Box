#!/bin/sh
# GL-MT300N-V2 / BusyBox ash
set -eu
umask 077
export LC_ALL=C
cfg=/etc/config/rtp2httpd
svc=/etc/init.d/rtp2httpd
playlist=/etc/rtp2httpd-local.m3u
fail() { echo "$*" >&2; exit 1; }
ask() { printf '%s' "$1" >&2; IFS= read -r reply || exit 1; }
confirm() { ask "$1 [y/N] "; case "$reply" in y|Y) ;; *) echo 已取消; exit 0;; esac; }
audit() {
    echo '=== UCI 摘要（仅选定字段） ==='
    for pkg in network wireless dhcp firewall rtp2httpd dropbear; do
        uci -q show "$pkg" | awk -F= '
        NF>=2 {
            n=split($1,a,"[.]"); key=a[n]; v=$2
            if(n==2 && v~/^[a-zA-Z0-9_-]+$/) {print; next}
            if(n!=3) next
            if(key=="name" && (a[1]=="network" || a[2]~/^@zone/) && v~/^\047[a-zA-Z0-9_+.-]+\047$/) {print;next}
            if(key~/^(src_ip|src_mac|ipset|src_dip|dest_ip|dest_mac|ipaddr|gateway|dns|listen_addr|bind|bind_address)$/) {
                print $1"=[已设置]"; next
            }
            if(a[1]=="rtp2httpd" && key~/m3u|token|auth|password|url|secret|key/) {
                print $1"=[已隐藏]"; next
            }
            if(key!~/^(proto|device|ifname|ports|network|type|interface|Interface|Port|mode|ignore|dhcpv4|dhcpv6|ra|ndp|peerdns|defaultroute|metric|igmp_snooping|enabled|disabled|input|output|forward|masq|src|dest|target|family|src_port|dest_port|src_dport|reflection|port|listen_port|upstream_interface|upstream_interface_multicast|upstream_interface_rtsp|upstream_interface_http|upstream_interface_fcc|multicast_interface|workers|worker_processes|log_level)$/) next
            if(key=="name" || NF!=2 || v~/[^A-Za-z0-9_@ .+\047,:!\/-]/ || v~/[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/ || v~/::/) next
            print
        }'
    done
    echo '=== 防火墙区域 ==='
    i=0
    while z=$(uci -q get "firewall.@zone[$i].name"); do
        echo "zone[$i] $z"
        i=$((i+1))
    done
    echo '=== 默认路由与组播路由（隐藏地址） ==='
    for family in -4 -6; do
        ip "$family" route show table all | awk -v f="$family" '
        $1=="default" || $1~/^224\.0\.0\.0\/4$/ {
            printf "%s %s",f,$1
            for(i=1;i<NF;i++) if($i~/^(dev|metric|table)$/) printf " %s %s",$i,$(i+1)
            print ""
        }'
    done
    echo '=== 接口状态 ==='
    for n in $(ubus list | grep "^network[.]interface[.]"); do
        printf '%s ' "$n"
        ubus call "$n" status | jsonfilter -e '@.up' -e '@.l3_device' -e '@.proto' | tr '\n' ' '
        echo
    done
    echo '=== TCP 监听（地址分类） ==='
    netstat -lntp 2>/dev/null | awk '$1~/^tcp/ {
        addr=$4; port=addr;sub(/^.*:/,"",port);sub(/:[0-9]+$/,"",addr)
        print $1,port,(addr~/^(0\.0\.0\.0|::|\*)$/?"通配":addr~/^(127\.|::1$)/?"回环":"指定地址"),$NF
    }'
    echo '=== 实际防火墙链及规则数量 ==='
    if command -v nft >/dev/null && nft list table inet fw4 >/dev/null 2>&1; then
        nft list table inet fw4 | awk '$1=="chain"{c=$2;next} c && $1=="}"{print c,count+0;c="";count=0;next} c && NF {
            count++
            if(c~/^(input|forward)(_|$)/) {
                line=c
                for(i=1;i<=NF;i++){
                    if($i~/^(tcp|udp|igmp|accept|reject|drop|return)$/) line=line" "$i
                    if($i~/^(saddr|daddr)$/) line=line" "$i"=[隐藏]"
                    if($i=="dport" && $(i+1)~/^[0-9-]+$/) line=line" dport="$(i+1)
                    if($i=="jump" && $(i+1)~/^[A-Za-z0-9_]+$/) line=line" jump="$(i+1)
                    if($i=="comment")break
                }
                if(line!=c) print line
            }
        }'
    elif command -v iptables >/dev/null; then
        iptables -S | awk '$1=="-P"{print} $1=="-A"{n[$2]++} END{for(c in n)print c,n[c]}'
    else echo 无法读取运行规则; fi
}
diagnose() {
    echo '=== IPTV 接口（无地址） ==='
    iface=wwan
    [ "$(get network.iptv.device)" != eth0.1 ] || iface=iptv
    status=$(ubus call "network.interface.$iface" status 2>/dev/null) || status=
    if [ -n "$status" ]; then
        for key in up available pending autostart device l3_device; do
            value=$(printf '%s\n' "$status" | jsonfilter -e "@.$key" 2>/dev/null || :)
            echo "$key=${value:-未知}"
        done
        if printf '%s\n' "$status" | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null | grep -q .; then
            echo IPv4=已取得
        else echo IPv4=未检测到; fi
    else echo "无法读取 $iface"; fi
    if command -v swconfig >/dev/null; then
        swconfig dev switch0 port 1 get link 2>/dev/null | awk '{for(i=1;i<=NF;i++)if($i~/^(link|speed):/)print $i}' || :
    fi
    ip -4 route show default | awk '{for(i=1;i<NF;i++)if($i=="dev")print "默认出口="$(i+1)}'
    echo '=== 代理配置检查 ==='
    if [ -s "$cfg" ]; then
        if uci show rtp2httpd >/dev/null 2>&1 && uci -q show rtp2httpd | grep -q '^rtp2httpd[.]'; then
            echo UCI=可解析
        else echo 'UCI=无法解析或无配置段，暂缓迁移'; fi
        awk '$1=="option" || $1=="list" {
            if($2~/^[a-zA-Z0-9_-]+$/){
                val="已隐藏"
                if($2~/interface/ && $3~/^\047?(eth0[.][12]|wwan|wan|br-lan|lan)\047?$/)val=$3
                print $2"="val
            }}' "$cfg"
    else echo 未找到配置文件; fi
    if pidof rtp2httpd >/dev/null; then echo 进程=运行中; else echo 进程=未检测到; fi
}
radio() {
    [ "$(uci -q get wireless.mt7628.type)" = mtk ] || fail 无法确认无线设备
    changes=$(uci changes wireless) || fail 无法检查无线配置
    [ -z "$changes" ] || fail 请先处理未提交的无线修改
    if [ "$1" = wifi-off ]; then
        disabled=1
        confirm '确认已验证 GoodCloud 或有线 SSH 可用，关闭 mt7628 无线并保存？'
    else
        disabled=0
        confirm '重新启用 mt7628 无线并保存？'
    fi
    uci set "wireless.mt7628.disabled=$disabled"
    uci commit wireless
    wifi reload
    echo "已提交 mt7628.disabled=$disabled，请核实无线状态"
}
# New devices only. Keep GL's wireless repeater (wwan) and management settings.
get() { uci -q get "$1" || :; }
plan() {
    grep -qi 'MT300N-V2' /tmp/sysinfo/model || fail 仅支持MT300N-V2
    [ "$(cat /etc/glversion)" = 4.3.31 ] || fail 仅支持GL固件4.3.31
    [ "$(get network.wan.device)" = eth0.2 ] && [ "$(get network.wan.proto)" = dhcp ] &&
    [ "$(get network.lan.device)" = br-lan ] || fail 需要原厂路由模式和DHCP上网
    [ -z "$(get network.iptv)" ] && [ "$(get network.wwan.device)" != eth0.1 ] ||
        fail 已配置IPTV，请使用restore
    bridge=
    i=0
    while [ -n "$(get "network.@device[$i]")" ]; do
        dev="network.@device[$i]"
        if [ "$(get "$dev.name")" = br-lan ]; then bridge=$dev; fi
        i=$((i+1))
    done
    [ -n "$bridge" ] && [ "$(get "$bridge.type")" = bridge ] &&
    [ "$(get "$bridge.ports")" = eth0.1 ] || fail 仅支持br-lan单端口eth0.1，未改动
    for pkg in network firewall; do
        changes=$(uci changes "$pkg") || fail 无法读取配置
        [ -z "$changes" ] || fail 请先处理未提交修改
        [ -f "/etc/config/$pkg" ] && [ ! -L "/etc/config/$pkg" ] || fail 配置文件异常
    done
    uci show firewall > "$tmp/fw"
    if grep -Eq "[.](name|network)='iptv'|[.]dest_port='5140'|^firewall[.]box_" "$tmp/fw"; then
        fail 已有IPTV或5140规则，请先核对
    fi
    i=0
    wan_ok=0
    while [ -n "$(get "firewall.@zone[$i]")" ]; do
        zone="firewall.@zone[$i]"
        if [ "$(get "$zone.name")" = wan ]; then
            case "$(get "$zone.input")" in DROP|REJECT) wan_ok=1;; esac
        fi
        i=$((i+1))
    done
    [ "$wan_ok" = 1 ] || fail WAN防火墙策略不符
    command -v fw4 >/dev/null || fail 需要fw4
    status=$(ubus call network.interface.wan status)
    addr=$(printf '%s\n' "$status" | jsonfilter -e '@["ipv4-address"][0].address')
    mask=$(printf '%s\n' "$status" | jsonfilter -e '@["ipv4-address"][0].mask')
    cidr=$(awk -v ip="$addr" -v m="$mask" 'BEGIN{
     if(split(ip,a,"[.]")!=4 || m !~ /^[0-9]+$/ || m<16 || m>30) exit 1
     for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || a[i]>255) exit 1
     if(!(a[1]==10 || (a[1]==172 && a[2]>=16 && a[2]<=31 && m>=12) || (a[1]==192 && a[2]==168 && m>=16))) exit 1
     for(i=1;i<=4;i++){
      n=m-8*(i-1); step=2^(8-(n<0?0:(n>8?8:n)))
      printf "%d%s",int(a[i]/step)*step,(i<4?".":"/")
     }
     print m
    }') || fail 未识别到可信私网候选地址，未修改
    mkdir -p "$tmp/stage" "$tmp/state"
    for pkg in network firewall; do cp "/etc/config/$pkg" "$tmp/stage/$pkg"; done
    stage delete "$bridge.ports"
    stage set "$bridge.bridge_empty=1"
    stage batch <<EOF_UCI
set network.iptv=interface
set network.iptv.device='eth0.1'
set network.iptv.proto='dhcp'
set network.iptv.defaultroute='0'
set network.iptv.peerdns='0'
set network.iptv.delegate='0'
set firewall.box_zone=zone
set firewall.box_zone.name='iptv'
add_list firewall.box_zone.network='iptv'
set firewall.box_zone.input='DROP'
set firewall.box_zone.output='ACCEPT'
set firewall.box_zone.forward='REJECT'
set firewall.box_dhcp=rule
set firewall.box_dhcp.src='iptv'
set firewall.box_dhcp.family='ipv4'
set firewall.box_dhcp.proto='udp'
set firewall.box_dhcp.dest_port='68'
set firewall.box_dhcp.target='ACCEPT'
set firewall.box_igmp=rule
set firewall.box_igmp.src='iptv'
set firewall.box_igmp.proto='igmp'
set firewall.box_igmp.family='ipv4'
set firewall.box_igmp.target='ACCEPT'
set firewall.box_mcast=rule
set firewall.box_mcast.src='iptv'
set firewall.box_mcast.proto='udp'
set firewall.box_mcast.family='ipv4'
set firewall.box_mcast.dest_ip='224.0.0.0/4'
set firewall.box_mcast.target='ACCEPT'
set firewall.box_http=rule
set firewall.box_http.src='wan'
set firewall.box_http.src_ip='$cidr'
set firewall.box_http.family='ipv4'
set firewall.box_http.proto='tcp'
set firewall.box_http.dest_port='5140'
set firewall.box_http.target='ACCEPT'
commit network
commit firewall
EOF_UCI
    # Re-read with a fresh delta directory so uncommitted changes cannot pass.
    mkdir -p "$tmp/clean"
    [ "$(uci -c "$tmp/stage" -P "$tmp/clean" get network.iptv.device)" = eth0.1 ] &&
    [ "$(uci -c "$tmp/stage" -P "$tmp/clean" get firewall.box_http.src_ip)" = "$cidr" ] || fail 预检失败
    echo "计划把 LAN 从 br-lan 分离为 IPTV DHCP，保留 WAN $addr，允许 $cidr 访问 TCP 5140。"
    echo '不开放 WAN 管理端口，不改 GoodCloud、原无线网络或交换机 VLAN。'
}
stage() { uci -c "$tmp/stage" -t "$tmp/state" "$@"; }
trial() {
    for pkg in network firewall; do cp -p "/etc/config/$pkg" "$old/$pkg"; done
    net_pending=1
    putfile "$tmp/stage/firewall" /etc/config/firewall
    putfile "$tmp/stage/network" /etc/config/network
    fw4 check
    /etc/init.d/network reload
    /etc/init.d/firewall reload
    echo '现在请将光猫 iTV 接入 LAN，等待 DHCP（最多 90 秒）。'
    tries=0
    while [ "$tries" -lt 45 ]; do
        if ubus call network.interface.iptv status 2>/dev/null |
           jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null | grep -q .; then break; fi
        sleep 2
        tries=$((tries+1))
    done
    [ "$tries" -lt 45 ] || fail IPTV未取得地址
    [ "$(ubus call network.interface.iptv status | jsonfilter -e '@.l3_device')" = eth0.1 ] || fail IPTV设备不符
    ip -4 route show default | grep -q 'dev eth0[.]2' || fail WAN默认路由异常
}
case ${1:-} in
  diagnose) diagnose; exit 0;;
  wifi-off|wifi-on) radio "$1"; exit 0;;
  audit) audit; exit 0;;
  check)
    cat /tmp/sysinfo/model /etc/glversion 2>/dev/null || :
    echo
    opkg list-installed | grep rtp2http || :
    df -h /overlay || :
    for c in curl awk jsonfilter uci uclient-fetch sha256sum pidof; do command -v "$c" || echo "缺少 $c"; done
    [ -s "$cfg" ] && echo "找到 $cfg"
    exit 0;;
  verify|backup|restore|check-restore|plan|init) mode=$1;;
  *) echo '用法 sh iptv.sh check|audit|diagnose|verify|wifi-off|wifi-on|backup|restore [用户/仓库]'; exit 1;;
esac
[ "$(id -u)" = 0 ] || fail 需要以root运行
for c in curl awk jsonfilter uci sha256sum pidof; do command -v "$c" >/dev/null || fail "缺少 $c，请先安装"; done
repo=${2:-}
if [ "$mode" = verify ] || [ "$mode" = plan ]; then repo=local/check; fi
if [ -z "$repo" ]; then ask 'GitHub 用户名/仓库名 > '; repo=$reply; fi
printf '%s\n' "$repo" | grep -Eq '^[a-zA-Z0-9_-]+/[a-zA-Z0-9_.-]+$' || fail 仓库名无效
tmp=$(mktemp -d /tmp/iptv.XXXXXX)
tty_state=
net_pending=0
pending=0
putfile() {
    cp "$1" "$2.iptv-$$" && chmod 600 "$2.iptv-$$" && mv -f "$2.iptv-$$" "$2"
}
cleanup() {
    trap - EXIT HUP INT TERM
    if [ "$net_pending" = 1 ]; then
        echo "请拔掉光猫 iTV 网线，原 LAN 的 DHCP 服务将恢复。" >&2
        echo "正在恢复网络和防火墙，备份目录 $old" >&2
        for pkg in network firewall; do
            putfile "$old/$pkg" "/etc/config/$pkg" || echo "回滚失败 $pkg" >&2
        done
        /etc/init.d/network reload || :
        /etc/init.d/firewall reload || :
    fi
    [ -z "$tty_state" ] || stty "$tty_state"
    if [ "$pending" = 1 ]; then
        echo "恢复未完成，正在回滚。原文件保存在 $old" >&2
        "$svc" stop || :
        for f in "$cfg" "$playlist"; do
            if [ -f "$old/${f##*/}" ]; then putfile "$old/${f##*/}" "$f" || echo "回滚失败 $f" >&2
            else rm -f "$f"; fi
        done
        "$svc" "$enabled" || :
        [ "$running" = 0 ] || "$svc" start || echo 原服务启动失败 >&2
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
api() {
    curl -q -fsS --connect-timeout 15 --max-time 90 -K "$tmp/auth" -o "$tmp/result" "$@" || fail 'GitHub 请求失败，请检查网络、令牌权限和仓库名'
}
field() { jsonfilter -i "$tmp/result" -e "$1"; }
# UCI and M3U are text. Preserve the final newline and UTF-8 bytes.
codec() {
    awk -v mode="$1" -v lines="${2:-0}" '
    function emit(x, k) {
        acc=acc*(2^width)+x
        bits+=width
        while(bits>=out) {
            bits-=out
            k=int(acc/(2^bits))
            acc-=k*(2^bits)
            if(mode=="url") printf "%%%02X",k
            else if(mode=="enc") printf "%s",substr(chars,k+1,1)
            else printf "%c",k
        }
    }
    BEGIN {
        chars="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        width=mode=="dec"?6:8
        out=mode=="enc"?6:8
        for(i=1;i<256;i++) ord[sprintf("%c",i)]=i
    }
    {
        for(i=1;i<=length($0);i++){
            c=substr($0,i,1)
            if(mode=="dec"){
                if(c~/[=\r]/) continue
                x=index(chars,c)
                if(!x) exit 1
                emit(x-1)
            } else {
                if(!(c in ord)) exit 1
                emit(ord[c])
            }
        }
        if(mode=="enc" && NR<=lines) emit(10)
    }
    END {
        if(mode=="enc" && bits)
            printf "%s%s",substr(chars,acc*(2^(6-bits))+1,1),bits==2?"==":"="
    }'
}
encode() {
    codec enc "$(wc -l < "$1")" < "$1"
}
validate() {
    file="$tmp/rtp2httpd"
    [ -s "$file" ] || fail 空配置
    oldkey='^[[:space:]]*option[[:space:]]+mcast-rejoin-interval[[:space:]]'
    if grep -Eq "$oldkey" "$file"; then
        [ "$(grep -Ec "$oldkey" "$file")" = 1 ] && ! grep -Eq '^[[:space:]]*option[[:space:]]+mcast_rejoin_interval[[:space:]]' "$file" || fail 重复的组播重入选项
        sed 's/^\([[:space:]]*option[[:space:]][[:space:]]*\)mcast-rejoin-interval\([[:space:]]\)/\1mcast_rejoin_interval\2/' "$file" > "$tmp/fixed"
        mv "$tmp/fixed" "$file"
        echo '临时副本已将 mcast-rejoin-interval 改为 mcast_rejoin_interval'
    fi
    mkdir -p "$tmp/state"
    uci -c "$tmp" -P "$tmp/state" show rtp2httpd > "$tmp/show" 2>/dev/null || fail UCI配置无效
    grep -Eq '^rtp2httpd[.][^.=]+=rtp2httpd$' "$tmp/show" || fail 缺少rtp2httpd服务段
}
case "$mode" in
    plan) plan; exit 0;;
    init) plan; approved=$cidr; [ -t 0 ] || fail 需要交互终端;;
esac
if [ "$mode" = backup ] || [ "$mode" = verify ]; then
    [ -s "$cfg" ] || fail "没有找到 $cfg，请核实安装的软件"
    cp "$cfg" "$tmp/rtp2httpd"
    validate
    if [ "$mode" = verify ]; then echo "临时副本校验通过，未修改原文件"; exit 0; fi
    ask '省份（如广东）> '; province=$reply
    ask '运营商 1 电信  2 联通  3 移动 > '
    case $reply in 1) carrier=电信;; 2) carrier=联通;; 3) carrier=移动;; *) fail 选择无效;; esac
    ask '城市或线路名称 [默认] > '; area=${reply:-默认}
    for label in "$province" "$area"; do
        [ -n "$label" ] && [ -z "$(printf %s "$label" | tr -d 'A-Za-z0-9_\200-\377')" ] || fail 名称仅允许中文英文数字下划线
    done
    name="$province--$carrier--$area.iptv"
    encode "$tmp/rtp2httpd" > "$tmp/package"
    echo >> "$tmp/package"
    if grep -Fq "file://$playlist" "$cfg"; then
        [ -s "$playlist" ] || fail 缺少本地播放列表
        encode "$playlist" >> "$tmp/package"
        echo >> "$tmp/package"
    fi
    if grep -F 'file://' "$cfg" | grep -Fv "file://$playlist" >/dev/null; then fail "请先将本地播放列表统一为 file://$playlist"; fi
    [ "$(wc -c < "$tmp/package")" -lt 1000000 ] || fail 备份过大
fi
if command -v stty >/dev/null; then
tty_state=$(stty -g)
stty -echo
ask 'GitHub 单仓库令牌（隐藏输入）> '
stty "$tty_state"; tty_state=
else
    printf 'GitHub 单仓库令牌（隐藏输入）> ' >&2
    IFS= read -rs reply || fail 请使用支持隐藏输入的BusyBox-ash
fi
echo
case "$reply" in ''|*[!a-zA-Z0-9_]*) fail 令牌格式无效;; esac
printf 'header = "Authorization: Bearer %s"\n' "$reply" > "$tmp/auth"
unset reply
url="https://api.github.com/repos/$repo"
api "$url"
[ "$(field '@.private')" = true ] || fail 只支持私有仓库
branch=$(field '@.default_branch')
api "$url/git/trees/$(printf %s "$branch" | sed 's|/|%2F|g')"
[ "$(field '@.truncated')" = false ] || fail 仓库目录不完整
tree=$(field '@.tree[@.path="profiles"].sha' || :)
: > "$tmp/list"
if [ -n "$tree" ]; then
    api "$url/git/trees/$tree"
    [ "$(field '@.truncated')" = false ] || fail 配置目录不完整
    field '@.tree[*].path' > "$tmp/files" || :
    while IFS= read -r entry; do
        [ -z "$(printf %s "$entry" | tr -d 'A-Za-z0-9_.\200-\377-')" ] || continue
        printf '%s\n' "$entry" | grep -E '^[^.-]+--(电信|联通|移动)--[^.-]+\.iptv$' >> "$tmp/list" || :
    done < "$tmp/files"
fi
lookup() {
    sha=
    if grep -Fxq -e "$name" "$tmp/list"; then
        sha=$(field "@.tree[@.path=\"$name\"].sha")
        printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{40}$' || fail 文件标识无效
    fi
}
if [ "$mode" = backup ]; then
    lookup
    if [ -n "$sha" ]; then action=覆盖; else action=新增; fi
    confirm "将$action $repo/profiles/$name，内容未加密，可能含订阅凭据。继续？"
    {
        printf '{"message":"Update IPTV profile","content":"'
        encode "$tmp/package"
        printf '"'
        [ -z "$sha" ] || printf ',"sha":"%s"' "$sha"
        printf '}'
    } > "$tmp/body"
    path=$(printf %s "$name" | codec url)
    api -X PUT --data-binary "@$tmp/body" "$url/contents/profiles/$path"
    sha=$(field '@.content.sha')
    printf '%s\n' "$sha" | grep -Eq '^[0-9a-f]{40}$' || fail 上传响应无效
    api "$url/git/blobs/$sha"
    field '@.content' > "$tmp/data"
    codec dec < "$tmp/data" > "$tmp/download"
    [ "$(sha256sum < "$tmp/download")" = "$(sha256sum < "$tmp/package")" ] || fail 上传回读失败
    echo "已备份 $name"
    exit 0
fi
[ -s "$tmp/list" ] || fail 仓库暂无可用配置
choose() {
    sort -u "$tmp/options" > "$tmp/menu"
    awk '{print NR ") " $0}' "$tmp/menu"
    ask "选择$1编号 > "
    case $reply in ''|*[!0-9]*|0*) fail 编号无效;; esac
    selected=$(sed -n "${reply}p" "$tmp/menu")
    [ -n "$selected" ] || fail 编号无效
}
awk -F '--' '{print $1}' "$tmp/list" > "$tmp/options"
choose 省份; province=$selected
awk -F '--' -v p="$province" '$1==p {print $2}' "$tmp/list" > "$tmp/options"
choose 运营商; carrier=$selected
awk -F '--' -v p="$province" -v c="$carrier" '$1==p && $2==c {sub(/\.iptv$/,"",$3);print $3}' "$tmp/list" > "$tmp/options"
choose 城市或线路; area=$selected
name="$province--$carrier--$area.iptv"
lookup
[ -n "$sha" ] || fail 找不到配置
case "$mode" in
    check-restore) echo "只读验证 $name";;
    init) confirm "确认使用 GoodCloud 或独立管理通道，已拔下 LAN 线，信任 $cidr，按计划初始化并恢复 $name？";;
    *) confirm "恢复 $province / $carrier / $area 并按需安装、启动 rtp2httpd？";;
esac
api "$url/git/blobs/$sha"
rm -f "$tmp/auth"
field '@.content' > "$tmp/data"
codec dec < "$tmp/data" > "$tmp/package"
[ "$(field '@.sha')" = "$sha" ] || fail Git对象不匹配
encode "$tmp/package" > "$tmp/roundtrip"
tr -d '\r\n' < "$tmp/data" > "$tmp/plain"
[ "$(sha256sum < "$tmp/roundtrip")" = "$(sha256sum < "$tmp/plain")" ] || fail 解码校验失败
sed -n '1p' "$tmp/package" | codec dec > "$tmp/rtp2httpd"
validate
if grep -Fq "file://$playlist" "$tmp/rtp2httpd"; then
    sed -n '2p' "$tmp/package" | codec dec > "$tmp/local"
    [ -s "$tmp/local" ] || fail 播放列表为空
fi
if [ "$mode" = check-restore ]; then
    echo "$name 下载、解码和配置校验通过，未安装软件或修改设备"
    exit 0
fi
if [ ! -x "$svc" ] || ! command -v rtp2httpd >/dev/null; then
    [ ! -e "$cfg" ] && [ ! -e "$svc" ] || fail 检测到残留安装，请先检查
    curl -q -fsS --max-time 60 -o "$tmp/install.sh" https://raw.githubusercontent.com/stackia/rtp2httpd/main/scripts/install-openwrt.sh
    sh "$tmp/install.sh" --lang zh
fi
[ -x "$svc" ] && command -v rtp2httpd >/dev/null || fail 安装未完成
[ -z "$(uci changes rtp2httpd 2>/dev/null || :)" ] || fail 请先处理未提交的UCI修改
old=$(mktemp -d /tmp/iptv-old.XXXXXX)
for f in "$cfg" "$playlist"; do
    [ ! -L "$f" ] || fail 不支持符号链接
    [ ! -e "$f" ] || cp "$f" "$old/"
done
enabled=disable; running=0
"$svc" enabled && enabled=enable
pidof rtp2httpd >/dev/null && running=1
if [ "$mode" = init ]; then
    plan
    [ "$cidr" = "$approved" ] || fail WAN网段已变化
    trial
fi
pending=1
[ ! -f "$tmp/local" ] || putfile "$tmp/local" "$playlist"
putfile "$tmp/rtp2httpd" "$cfg"
"$svc" enable
"$svc" restart
sleep 3
pidof rtp2httpd >/dev/null || fail '服务未运行，请检查 disabled 设置及 logread -e rtp2httpd'
if [ "$mode" = init ]; then
    echo "测试 http://$addr:5140/playlist.m3u 和 GoodCloud。180 秒内输入 KEEP 保留，其他输入或超时回滚。"
    if ! read -r -t 180 answer || [ "$answer" != KEEP ]; then fail 未确认; fi
fi
net_pending=0
pending=0
echo "已恢复 $name，进程已启动。原文件在 $old（重启后清除），请实测频道。"
if [ "$mode" = init ]; then
    echo '已保留网络设置。仍依赖无线管理时，请在下一个提示选择 n。'
    radio wifi-off
fi
