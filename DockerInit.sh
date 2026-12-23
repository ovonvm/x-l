#!/bin/sh
# 仅在构建镜像时准备运行组件；面板运行时不再自动更新这些文件。
set -eu
case "${1:-amd64}" in
    amd64|"") PLATFORM="amd64"; XRAY_ZIP="64" ;;
    arm64|armv8|aarch64) PLATFORM="arm64"; XRAY_ZIP="arm64-v8a" ;;
    *) echo "DockerInit: 仅支持 amd64、arm64，当前为 ${1}" >&2; exit 1 ;;
esac
XRAY_BIN="xray-linux-${PLATFORM}"
MTG_BIN="mtg-linux-${PLATFORM}"
# 固定版本见 release.yml；此处从上游发布页取得对应架构的预编译文件。
XRAY_VER="v26.12.22"
MTG_MULTI_VER=$(curl -sfL "https://api.github.com/repos/mhsanaei/mtg-multi/releases/latest" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1)
if [ -z "$MTG_MULTI_VER" ]; then
    echo "DockerInit: 无法取得 mtg-multi 版本号" >&2
    exit 1
fi
mkdir -p build/bin
cd build/bin
curl -fsSLRO "https://github.com/XTLS/Xray-core/releases/download/${XRAY_VER}/Xray-linux-${XRAY_ZIP}.zip"
unzip -q "Xray-linux-${XRAY_ZIP}.zip"
rm -f "Xray-linux-${XRAY_ZIP}.zip" geoip.dat geosite.dat
mv xray "${XRAY_BIN}"
MTG_PKG="mtg-multi-${MTG_MULTI_VER#v}-linux-${PLATFORM}"
MTG_URL="https://github.com/mhsanaei/mtg-multi/releases/download/${MTG_MULTI_VER}/${MTG_PKG}.tar.gz"
curl -fsSL -o "${MTG_PKG}.tar.gz" "$MTG_URL"
tar -xzf "${MTG_PKG}.tar.gz"
mv "${MTG_PKG}/mtg-multi" "${MTG_BIN}"
rm -rf "${MTG_PKG}" "${MTG_PKG}.tar.gz"
chmod +x "${MTG_BIN}"
curl -fsSL -o geoip.dat https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat
curl -fsSL -o geosite.dat https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat
cd ../..
