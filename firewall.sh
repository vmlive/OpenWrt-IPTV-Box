#!/bin/sh
# For the existing MT300N-V2 layout only. Run with BusyBox ash.
set -eu
umask 077
fail() { echo "$*" >&2; exit 1; }
get() { uci -q get "$1" || :; }
[ "$(id -u)" = 0 ] || fail 需要root
[ "$(get network.wan.device)" = eth0.2 ] && [ "$(get network.wwan.device)" = eth0.1 ] || fail 接口布局不符
[ "$(get firewall.@zone[1].name)" = wan ] && [ "$(get firewall.@zone[1].input)" = DROP ] || fail WAN区域不符
[ "$(get firewall.@zone[2].name)" = iptv ] && [ "$(get firewall.@zone[2].network)" = wwan ] || fail IPTV区域不符
r='firewall.@rule[5]'
f='firewall.@forwarding[1]'
[ "$(get "$r.src")" = wan ] && [ "$(get "$r.proto")" = tcp ] &&
[ "$(get "$r.dest_port")" = 5140 ] && [ "$(get "$r.target")" = ACCEPT ] &&
[ -z "$(get "$r.dest")$(get "$r.src_ip")$(get "$r.family")" ] || fail 5140规则已调整或布局不符
[ "$(get "$f.src")" = wan ] && [ "$(get "$f.dest")" = iptv ] || fail 转发规则不符
status=$(ubus call network.interface.wan status)
addr=$(printf '%s\n' "$status" | jsonfilter -e '@["ipv4-address"][0].address')
mask=$(printf '%s\n' "$status" | jsonfilter -e '@["ipv4-address"][0].mask')
cidr=$(awk -v ip="$addr" -v m="$mask" 'BEGIN{
 if(split(ip,a,"[.]")!=4 || m !~ /^[0-9]+$/ || m<8 || m>30) exit 1
 for(i=1;i<=4;i++) if(a[i]!~/^[0-9]+$/ || a[i]>255) exit 1
 if(!(a[1]==10 || (a[1]==172 && a[2]>=16 && a[2]<=31 && m>=12) || (a[1]==192 && a[2]==168 && m>=16))) exit 1
 for(i=1;i<=4;i++){
  n=m-8*(i-1); step=2^(8-(n<0?0:(n>8?8:n)))
  printf "%d%s",int(a[i]/step)*step,(i<4?".":"/")
 }
 print m
}') || fail 未识别到可信私网候选地址，未修改
echo "计划仅允许 $cidr 通过 WAN 规则访问 TCP 5140，禁用 WAN 到 IPTV 的区域转发，保留 NAT。"
case ${1:-preview} in
 preview) exit 0;;
 apply) ;;
 *) fail 参数仅支持preview或apply;;
esac
[ -t 0 ] && [ -x /sbin/fw4 ] || fail 需要交互终端和fw4
printf '请核实该网段全可信且已准备测试播放。输入 APPLY 试用 120 秒 > '
read -r answer
[ "$answer" = APPLY ] || exit 0
changes=$(uci changes firewall)
[ -z "$changes" ] || fail 存在未提交的防火墙变更
dir=$(mktemp -d /tmp/iptv-fw.XXXXXX)
cp -p /etc/config/firewall "$dir/original"
echo "原配置 $dir/original"
rollback() {
    trap - EXIT HUP INT TERM
    uci revert firewall || :
    cp -p "$dir/original" /etc/config/firewall && /etc/init.d/firewall reload || echo '回滚异常，请现场检查' >&2
}
trap rollback EXIT
trap 'exit 1' HUP INT TERM
uci set "$r.family=ipv4"
uci set "$r.src_ip=$cidr"
uci set "$f.enabled=0"
# Test the staged UCI changes before writing them to flash.
fw4 check
/etc/init.d/firewall reload
printf '请测试直播、回看、GoodCloud 和 SSH。120 秒内输入 KEEP 保存，其他输入回滚 > '
if read -r -t 120 answer && [ "$answer" = KEEP ]; then
    uci commit firewall
    trap - EXIT HUP INT TERM
    echo 已保存
else
    echo 正在回滚
    exit 1
fi
