#!/bin/bash

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
plain='\033[0m'

cur_dir=$(pwd)

# check root
[[ $EUID -ne 0 ]] && echo -e "${red}错误：${plain} 必须使用root用户运行此脚本！\n" && exit 1

# check os
if [[ -f /etc/redhat-release ]]; then
    release="centos"
elif cat /etc/issue | grep -Eqi "debian"; then
    release="debian"
elif cat /etc/issue | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /etc/issue | grep -Eqi "centos|red hat|redhat"; then
    release="centos"
elif cat /proc/version | grep -Eqi "debian"; then
    release="debian"
elif cat /proc/version | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /proc/version | grep -Eqi "centos|red hat|redhat"; then
    release="centos"
else
    echo -e "${red}未检测到系统版本，请联系脚本作者！${plain}\n" && exit 1
fi

arch=$(arch)

if [[ $arch == "x86_64" || $arch == "x64" || $arch == "amd64" ]]; then
    arch="64"
elif [[ $arch == "aarch64" || $arch == "arm64" ]]; then
    arch="arm64-v8a"
elif [[ $arch == "s390x" ]]; then
    arch="s390x"
else
    arch="64"
    echo -e "${red}检测架构失败，使用默认架构: ${arch}${plain}"
fi

echo "架构: ${arch}"

if [ "$(getconf WORD_BIT)" != '32' ] && [ "$(getconf LONG_BIT)" != '64' ] ; then
    echo "本软件不支持 32 位系统(x86)，请使用 64 位系统(x86_64)，如果检测有误，请联系作者"
    exit 2
fi

os_version=""

# os version
if [[ -f /etc/os-release ]]; then
    os_version=$(awk -F'[= ."]' '/VERSION_ID/{print $3}' /etc/os-release)
fi
if [[ -z "$os_version" && -f /etc/lsb-release ]]; then
    os_version=$(awk -F'[= ."]+' '/DISTRIB_RELEASE/{print $2}' /etc/lsb-release)
fi

if [[ x"${release}" == x"centos" ]]; then
    if [[ ${os_version} -le 6 ]]; then
        echo -e "${red}请使用 CentOS 7 或更高版本的系统！${plain}\n" && exit 1
    fi
elif [[ x"${release}" == x"ubuntu" ]]; then
    if [[ ${os_version} -lt 16 ]]; then
        echo -e "${red}请使用 Ubuntu 16 或更高版本的系统！${plain}\n" && exit 1
    fi
elif [[ x"${release}" == x"debian" ]]; then
    if [[ ${os_version} -lt 8 ]]; then
        echo -e "${red}请使用 Debian 8 或更高版本的系统！${plain}\n" && exit 1
    fi
fi

install_base() {
    if [[ x"${release}" == x"centos" ]]; then
        yum install epel-release -y
        yum install wget curl unzip tar crontabs socat ca-certificates -y
    else
        apt update -y
        apt install wget curl unzip tar cron socat ca-certificates -y
    fi
}

# 0: running, 1: not running, 2: not installed
check_status() {
    if [[ ! -f /etc/systemd/system/XrayR.service ]]; then
        return 2
    fi
    temp=$(systemctl status XrayR | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
    if [[ x"${temp}" == x"running" ]]; then
        return 0
    else
        return 1
    fi
}

install_acme() {
    curl https://get.acme.sh | sh
}

# 新版本全部放在临时目录里准备，出错时删掉临时目录，现有安装保持原样
install_failed() {
    echo -e "${red}$1，现有的 XrayR 未做改动${plain}"
    cd /
    rm -rf "${staging_dir}"
    exit 1
}

download_file() {
    wget -q -O "$2" "$1" && [[ -s "$2" ]]
}

# 下载程序、服务文件和 geo 数据，并确认新程序能运行
prepare_XrayR_release() {
    local version_param="$1"
    local url=""

    if [[ -z "$version_param" ]]; then
        last_version=$(curl -fsSL "https://api.github.com/repos/HungSoKie/XrayR/releases/latest" | grep '"tag_name":' | sed -E 's/.*"([^"]+)".*/\1/')
        if [[ -z "$last_version" ]]; then
            install_failed "检测 XrayR 版本失败，可能是超出 Github API 限制，请稍后再试，或手动指定 XrayR 版本安装"
        fi
        echo -e "检测到 XrayR 最新版本：${last_version}，开始安装"
    else
        # XrayR 的版本标签不带 v
        last_version=${version_param#v}
        echo -e "开始安装 XrayR ${last_version}"
    fi

    url="https://github.com/HungSoKie/XrayR/releases/download/${last_version}/XrayR-linux-${arch}.zip"
    download_file "$url" "${staging_dir}/XrayR-linux.zip" ||
        install_failed "下载 XrayR ${last_version} 失败，请确保此版本存在且服务器能够下载 Github 的文件"

    unzip -oq "${staging_dir}/XrayR-linux.zip" -d "${staging_dir}" || install_failed "解压 XrayR 失败"
    rm -f "${staging_dir}/XrayR-linux.zip"
    [[ -s "${staging_dir}/XrayR" ]] || install_failed "安装包里缺少 XrayR"
    chmod +x "${staging_dir}/XrayR"
    "${staging_dir}/XrayR" version >/dev/null 2>&1 || install_failed "新下载的 XrayR 无法运行"

    download_file "https://github.com/HungSoKie/XrayR-release/raw/master/XrayR.service" "${staging_dir}/XrayR.service.new" &&
        grep -q '^\[Service\]' "${staging_dir}/XrayR.service.new" ||
        install_failed "下载 XrayR.service 失败"

    mkdir -p "${staging_dir}/geo.latest"
    download_file "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" "${staging_dir}/geo.latest/geoip.dat" ||
        install_failed "下载最新 geoip.dat 失败，请确保你的服务器能够访问 Github"
    download_file "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" "${staging_dir}/geo.latest/geosite.dat" ||
        install_failed "下载最新 geosite.dat 失败，请确保你的服务器能够访问 Github"
}

replace_XrayR_directory() {
    local backup_dir="/usr/local/XrayR.old"

    # mktemp 建出来的目录只有 root 能进
    chmod 755 "${staging_dir}" || install_failed "设置目录权限失败"
    if [[ -f /etc/systemd/system/XrayR.service ]]; then
        systemctl stop XrayR
    fi

    rm -rf "${backup_dir}"
    if [[ -e /usr/local/XrayR ]]; then
        mv /usr/local/XrayR "${backup_dir}" || install_failed "备份旧版本失败"
    fi

    if ! mv "${staging_dir}" /usr/local/XrayR; then
        [[ -e "${backup_dir}" ]] && mv "${backup_dir}" /usr/local/XrayR
        install_failed "替换 XrayR 目录失败"
    fi

    rm -rf "${backup_dir}"
}

install_XrayR() {
    local had_config=false
    local service_failed=false
    local default_file=""
    local status=0

    mkdir -p /usr/local
    staging_dir=$(mktemp -d /usr/local/XrayR.new.XXXXXX) || {
        echo -e "${red}创建临时目录失败${plain}"
        exit 1
    }

    prepare_XrayR_release "$1"
    replace_XrayR_directory

    cd /usr/local/XrayR/ || exit 1
    mkdir /etc/XrayR/ -p
    mv XrayR.service.new /etc/systemd/system/XrayR.service
    chmod 644 /etc/systemd/system/XrayR.service
    cp geo.latest/geoip.dat geo.latest/geosite.dat /etc/XrayR/
    rm -rf geo.latest
    systemctl daemon-reload
    systemctl enable XrayR
    echo -e "${green}XrayR ${last_version}${plain} 安装完成，已设置开机自启"

    if [[ -f /etc/XrayR/config.yml ]]; then
        had_config=true
    fi

    # 启动前先补齐缺少的默认文件，配置里引用的 JSON 文件要先存在
    for default_file in config.yml dns.json route.json custom_outbound.json custom_inbound.json rulelist; do
        if [[ ! -f /etc/XrayR/${default_file} ]]; then
            cp "${default_file}" /etc/XrayR/
        fi
    done
    chmod 600 /etc/XrayR/config.yml

    if [[ $had_config == false ]]; then
        echo -e ""
        echo -e "全新安装，请先参看教程：https://github.com/XrayR-project/XrayR，配置必要的内容"
    else
        systemctl start XrayR
        sleep 2
        check_status || status=$?
        echo -e ""
        if [[ $status == 0 ]]; then
            echo -e "${green}XrayR 重启成功${plain}"
        else
            echo -e "${red}XrayR 可能启动失败，请稍后使用 XrayR log 查看日志信息，若无法启动，则可能更改了配置格式，请前往 wiki 查看：https://github.com/HungSoKie/XrayR/wiki${plain}"
            service_failed=true
        fi
    fi

    # 下载失败时保留原来的管理脚本
    local manager_file=""
    manager_file=$(mktemp /tmp/XrayR_manager.XXXXXX)
    if curl -fsSL https://raw.githubusercontent.com/HungSoKie/XrayR-release/master/XrayR.sh -o "$manager_file" &&
        head -n 1 "$manager_file" | grep '^#!' >/dev/null; then
        cp "$manager_file" /usr/bin/XrayR
        chmod 755 /usr/bin/XrayR
        ln -sf /usr/bin/XrayR /usr/bin/xrayr # 小写兼容
    else
        echo -e "${yellow}管理脚本下载失败，/usr/bin/XrayR 未更新${plain}"
    fi
    rm -f "$manager_file"
    cd $cur_dir
    rm -f install.sh
    echo -e ""
    echo "XrayR 管理脚本使用方法 (兼容使用xrayr执行，大小写不敏感): "
    echo "------------------------------------------"
    echo "XrayR                    - 显示管理菜单 (功能更多)"
    echo "XrayR start              - 启动 XrayR"
    echo "XrayR stop               - 停止 XrayR"
    echo "XrayR restart            - 重启 XrayR"
    echo "XrayR status             - 查看 XrayR 状态"
    echo "XrayR enable             - 设置 XrayR 开机自启"
    echo "XrayR disable            - 取消 XrayR 开机自启"
    echo "XrayR log                - 查看 XrayR 日志"
    echo "XrayR update             - 更新 XrayR"
    echo "XrayR update x.x.x       - 更新 XrayR 指定版本"
    echo "XrayR config             - 显示配置文件内容"
    echo "XrayR install            - 安装 XrayR"
    echo "XrayR uninstall          - 卸载 XrayR"
    echo "XrayR version            - 查看 XrayR 版本"
    echo "------------------------------------------"

    # 调用方靠退出状态判断安装是否成功
    [[ $service_failed == false ]]
}

echo -e "${green}开始安装${plain}"
install_base
# install_acme
install_XrayR $1
