#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

export MEOW_TOOLS="${MEOW_TOOLS:-$HOME/.local/share/meow/tools}"
export OVERTONE_TC="${OVERTONE_TC:-$HOME/.local/share/meow/toolchain/bin}"
export OVERTONE_LD="${OVERTONE_LD:-$HOME/Downloads/Xcode-15.4.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/ld}"

export OVERTONE_SDK_V7="${OVERTONE_SDK_V7:-$MEOW_TOOLS/theos/sdks/iPhoneOS6.1.sdk}"
export OVERTONE_SDK_V64="${OVERTONE_SDK_V64:-$MEOW_TOOLS/theos/sdks/iPhoneOS16.5.sdk}"

export OVERTONE_OPENSSL_V7="${OVERTONE_OPENSSL_V7:-$HOME/legacy-apps/yozora/build/core/deps/armv7/web}"
export OVERTONE_OPENSSL_V64="${OVERTONE_OPENSSL_V64:-$HOME/legacy-apps/yozora/build/core/deps/arm64/web}"

if [ -f local/build.env ]; then
    source local/build.env
fi

for var in OVERTONE_TC OVERTONE_LD \
    OVERTONE_SDK_V7 OVERTONE_SDK_V64 \
    OVERTONE_OPENSSL_V7 OVERTONE_OPENSSL_V64
do
    path="${!var}"
    if [ ! -e "$path" ]; then
        echo "ERROR: $var: $path"
        exit 1
    fi
    echo "OK: $var"
done

meow build 2>&1 | tee build-log.txt

echo
echo "Build completed"
find build/ios -type f \( -name '*.ipa' -o -name '*.deb' \) \
    -exec ls -lh {} \;

# Автоматическая установка .deb на джейлбрейкнутое устройство по SSH.
# Пароль не пишется в файлы и не передаётся в аргументах процессов:
# задайте OVERTONE_SSH_PASS в окружении или в local/build.env.
OVERTONE_AUTO_INSTALL="${OVERTONE_AUTO_INSTALL:-0}"
OVERTONE_DEVICE="${OVERTONE_DEVICE:-root@127.0.0.1}"
# По умолчанию берём порт уже запущенного iproxy (обычно 2222),
# иначе 2222. Можно переопределить OVERTONE_SSH_PORT в окружении.
if [ -z "${OVERTONE_SSH_PORT:-}" ] && command -v lsof >/dev/null 2>&1; then
    OVERTONE_SSH_PORT=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null \
        | grep '[i]proxy' \
        | sed -n 's/.*TCP [^:]*: \([0-9][0-9]*\).*/\1/p' \
        | head -n 1 || true)
fi
OVERTONE_SSH_PORT="${OVERTONE_SSH_PORT:-2222}"
OVERTONE_SSH_PASS="${OVERTONE_SSH_PASS:-}"

if [ "$OVERTONE_AUTO_INSTALL" = 1 ] || [ "$OVERTONE_AUTO_INSTALL" = yes ]; then
    version=$(sed -n 's/^Version: //p' packaging/DEBIAN/control)
    deb="build/ios/chistocloud-v${version}-${OVERTONE_INSTALL_ARCH:-arm64}.deb"
    if [ -z "$version" ] || [ ! -f "$deb" ]; then
        echo "ERROR: expected package not found: $deb" >&2
        exit 1
    fi
    if [ -z "$OVERTONE_SSH_PASS" ]; then
        echo "ERROR: OVERTONE_SSH_PASS is empty (set it in local/build.env or pass OVERTONE_SSH_PASS=...)" >&2
        echo "       set OVERTONE_AUTO_INSTALL=0 to skip device install" >&2
        exit 1
    fi
    export OVERTONE_SSH_PASS

    # sshpass -e передаёт пароль через окружение; если его нет, используем
    # встроенный в macOS expect, также не кладя пароль в командную строку.
    ot_remote() {
        if command -v sshpass >/dev/null 2>&1; then
            SSHPASS="$OVERTONE_SSH_PASS" sshpass -e "$@"
        elif command -v expect >/dev/null 2>&1; then
            expect -f - "$@" <<'EXP'
set timeout 600
spawn {*}[lrange $argv 0 end]
expect {
    -re "(?i)are you sure you want to continue" { send "yes\r"; exp_continue }
    -re "(?i)password:" { send "$env(OVERTONE_SSH_PASS)\r"; exp_continue }
    eof { set st [wait]; exit [lindex $st 3] }
}
EXP
        else
            echo "ERROR: install sshpass or expect for password SSH" >&2
            return 1
        fi
    }

    remote_deb="/tmp/$(basename "$deb")"
    echo "Installing $(basename "$deb") on $OVERTONE_DEVICE:$OVERTONE_SSH_PORT ..."
    ssh_opts=(-o PreferredAuthentications=password -o PubkeyAuthentication=no
              -o HostKeyAlgorithms=+ssh-rsa
              -o PubkeyAcceptedKeyTypes=+ssh-rsa
              -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null)
    ot_remote scp -O "${ssh_opts[@]}" -P "$OVERTONE_SSH_PORT" "$deb" "$OVERTONE_DEVICE:$remote_deb"
    ot_remote ssh "${ssh_opts[@]}" -p "$OVERTONE_SSH_PORT" "$OVERTONE_DEVICE"         "dpkg -i '$remote_deb'; rc=\$?; rm -f '$remote_deb'; exit \$rc"
    echo "Device install completed"
fi
