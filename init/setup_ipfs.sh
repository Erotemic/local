#!/usr/bin/env bash
__doc__="
Minimal requirements bash script to install and init IPFS


Based on old code in:
    ~/code/shitspotter/dev/standalone_install_ipfs.sh

Requires:
    python or python3
    curl
    tmux (optional)

Test:
    docker run -it python bash

    # End-to-end test
    export PATH=$HOME/.local/bin:$PATH
    apt update -y && apt install curl -y && curl https://raw.githubusercontent.com/Erotemic/shitspotter/main/dev/standalone_install_ipfs.sh > standalone_install_ipfs.sh
    source standalone_install_ipfs.sh
    main

    source ~/local/init/setup_ipfs.sh
"

export INSTALL_PREFIX=$HOME/.local
# Ensure you have this installed in your path
export PATH=$INSTALL_PREFIX/bin:$PATH


# Note: you may want to set these explicitly in your local bashrc
#export IPFS_PATH=$HOME/.ipfs
#export IPFS_CLUSTER_PATH=$HOME/.ipfs-cluster


# FIXME: Figure this out on a per-machine basis
# NOTE: its very important that this enviornment variable be the same between
# local ipfs pin commands and the systemctl service running your ipfs daemon
export IPFS_PATH=/data/ipfs
export IPFS_CLUSTER_PATH=/data/ipfs-cluster
# Prefer flash storage when present; otherwise default to /data.
if test -d /flash/ipfs; then
    export IPFS_PATH=/flash/ipfs
else
    export IPFS_PATH=/data/ipfs
fi

if test -d /flash/ipfs-cluster; then
    export IPFS_CLUSTER_PATH=/flash/ipfs-cluster
else
    export IPFS_CLUSTER_PATH=/data/ipfs-cluster
fi
#export IPFS_PATH=/flash/ipfs
#export IPFS_CLUSTER_PATH=/flash/ipfs-cluster


apt_ensure(){
    __doc__="
    Checks to see if the packages are installed and installs them if needed.

    The main reason to use this over normal apt install is that it avoids sudo
    if we already have all requested packages.

    Args:
        *ARGS : one or more requested packages

    Environment:
        UPDATE : if this is populated also runs and apt update

    Example:
        apt_ensure git curl htop
    "
    # Note the $@ is not actually an array, but we can convert it to one
    # https://linuxize.com/post/bash-functions/#passing-arguments-to-bash-functions
    ARGS=("$@")
    MISS_PKGS=()
    HIT_PKGS=()
    # Root on docker does not use sudo command, but users do
    if [ "$(whoami)" == "root" ]; then
        _SUDO=""
    else
        _SUDO="sudo "
    fi
    # shellcheck disable=SC2068
    for PKG_NAME in ${ARGS[@]}
    do
        #apt_ensure_single $EXE_NAME
        RESULT=$(dpkg -l "$PKG_NAME" | grep "^ii *$PKG_NAME")
        if [ "$RESULT" == "" ]; then
            echo "Do not have PKG_NAME='$PKG_NAME'"
            # shellcheck disable=SC2268,SC2206
            MISS_PKGS=(${MISS_PKGS[@]} "$PKG_NAME")
        else
            echo "Already have PKG_NAME='$PKG_NAME'"
            # shellcheck disable=SC2268,SC2206
            HIT_PKGS=(${HIT_PKGS[@]} "$PKG_NAME")
        fi
    done
    if [ "${#MISS_PKGS}" -gt 0 ]; then
        if [ "${UPDATE}" != "" ]; then
            $_SUDO apt update -y
        fi
        $_SUDO apt install -y "${MISS_PKGS[@]}"
    else
        echo "No missing packages"
    fi
}


ensure_required_packages(){
    __doc__="
    Try to install apt packages if we dont have them
    "

    # Root on docker does not use sudo command, but users do
    if [ "$(whoami)" == "root" ]; then
        _SUDO=""
    else
        _SUDO="sudo "
    fi
    if [ "$(type -P python3)" != "" ]; then
        if [ "$(type -P python)" != "" ]; then
            $_SUDO apt update && $_SUDO apt install python3
        fi
    fi
    if [ "$(type -P tmux)" != "" ]; then
        $_SUDO apt update && $_SUDO apt install tmux
    fi
    if [ "$(type -P curl)" != "" ]; then
        $_SUDO apt update && $_SUDO apt install curl
    fi
}



system_python(){
    __doc__="
    Return name of system python
    "
    if [ "$(type -P python)" != "" ]; then
        echo "python"
    elif [ "$(type -P python3)" != "" ]; then
        echo "python3"
    else
        echo "python"
    fi
}


codeblock()
{
    if [ "-h" == "$1" ] || [ "--help" == "$1" ]; then
        # Use codeblock to show the usage of codeblock, so you can use
        # codeblock while you codeblock.
        # shellcheck disable=SC2016
        codeblock '
            Unindents code before its executed so you can maintain a pretty
            indentation in your code file. Multiline strings simply begin
            with
                "$(codeblock "
            and end with
                ")"

            Usage:
               codeblock <TEXT>

            Args:
               TEXT : text to remove leading indentation of

            Example:
               echo "$(codeblock "
                    a long
                    multiline string.
                    this is the last line that will be considered.
                    ")"

               # No indentation errors
               python -c "$(codeblock "
                   import math
                   for i in range(10):
                       print(math.factorial(i))
                   ")"
        '
    else
        # Prevents python indentation errors in bash
        #python -c "from textwrap import dedent; print(dedent('$1').strip('\n'))"
        local PYEXE
        PYEXE=$(system_python)
        echo "$1" | $PYEXE -c "import sys; from textwrap import dedent; print(dedent(sys.stdin.read()).strip('\n'))"
    fi
}


sudo_writeto()
{
    __doc__="
    Unindents text and writes it to a file with sudo privledges

    Usage:
        sudo_writeto <fpath> <text>
    "
    # NOTE: FAILS WITH QUOTES IN BODY
    fpath=$1
    text=$2
    fixed_text=$(codeblock "$text")
    # IS THERE A BETTER WAY TO FORWARD AN ENV TO SUDO SO sudo writeto works
    sudo sh -c "echo \"$fixed_text\" > $fpath"
}


verify_hash(){
    # shellcheck disable=SC2016
    __doc__='
    Verifies the hash of a file

    Example:
        FPATH="$(which ls)"
        EXPECTED_HASH=4ef89baf437effd684a125da35674dc6147ef2e34b76d11ea0837b543b60352f
        verify_hash $FPATH $EXPECTED_HASH
    '
    local FPATH=${1:-${FPATH:-"Unspecified"}}
    local EXPECTED_HASH=${2:-${EXPECTED_HASH:-'*'}}
    local HASHER=${3:-sha256sum}
    local VERBOSE=${4:-${VERBOSE:-"3"}}

    $(system_python) -c "import sys; sys.exit(0 if ('$HASHER' in {'sha256sum', 'sha512sum'}) else 1)"
    # shellcheck disable=SC2181
    if [ $? -ne 0 ]; then
        echo "HASHER = $HASHER is not in the known list"
        return 1
    fi

    # Get the hash
    local GOT_HASH
    GOT_HASH=$($HASHER "$FPATH" | cut -d' ' -f1)
    echo "FPATH = $FPATH"
    echo "GOT_HASH = $GOT_HASH"

    # Verify the hash
    if [[ "$GOT_HASH" != $EXPECTED_HASH* ]]; then
        codeblock "
            Checking hash
                * GOT_HASH      = '$GOT_HASH'
                * EXPECTED_HASH = '$EXPECTED_HASH'
            Downloaded file does not match hash!
            DO NOT CONTINUE WITHOUT VALIDATING NEW VERSION AND UPDATING THE HASH!
        "
        return 1
    else
        if [ "$VERBOSE" -ge 1 ]; then
            codeblock "
                Checking hash
                    * GOT_HASH      = '$GOT_HASH'
                    * EXPECTED_HASH = '$EXPECTED_HASH'
                Hash prefixes match
                "
        fi
        return 0
    fi
}


curl_verify_hash(){
    __doc__='
    A thin wrapper around curl that adds the feature where it will return a
    failure integer code if the hash of the downloaded file does not match an
    expected version.

    Usage:
        curl_verify_hash <URL> <DST> <EXPECTED_HASH> [HASHER] [CURL_OPTS] [VERBOSE]

    Args:
        URL : the url to download
        DST : the destination for the file
        EXPECTED_HASH : the prefix of the expected hash
        HASHER : the hasher to use use (defaults to sha256sum)
        CURL_OPTS : any additional options to CURL
        VERBOSE : for debugging

    References:
        https://github.com/curl/curl/issues/1399

    Example:
        URL=https://file-examples-com.github.io/uploads/2017/02/file_example_JSON_1kb.json \
        DST=file_example_JSON_1kb.json \
        VERBOSE=0 \
        EXPECTED_HASH="aa20e971f6a0a7c482f3ed70cc6edc" \
            curl_verify_hash
    '
    local URL=${1:-${URL:-""}}
    local DEFAULT_DST
    DEFAULT_DST=$(basename "$URL")
    local DST=${2:-${DST:-$DEFAULT_DST}}
    local EXPECTED_HASH=${3:-${EXPECTED_HASH:-'*'}}
    local HASHER=${4:-sha256sum}
    local CURL_OPTS=${5:-"${CURL_OPTS}"}
    local VERBOSE=${6:-${VERBOSE:-"3"}}

    $(system_python) -c "import sys; sys.exit(0 if ('$HASHER' in {'sha256sum', 'sha512sum'}) else 1)"
    # shellcheck disable=SC2181
    if [ $? -ne 0 ]; then
        echo "HASHER = $HASHER is not in the known list"
        return 1
    fi

    if [ "$VERBOSE" -ge 3 ]; then
        codeblock "
            curl_verify_hash
                * URL='$URL'
                * DST='$DST'
                * CURL_OPTS='$CURL_OPTS'
            "
    fi

    # Download the file
    # shellcheck disable=SC2086
    curl $CURL_OPTS "$URL" --output "$DST"

    # Verify the hash
    verify_hash "$DST" "$EXPECTED_HASH" "$HASHER" "$VERBOSE"
    return $?
}


install_prereqs(){
    if [ "$(type -P python)" != "" ]; then
        if [ "$(type -P python3)" != "" ]; then
            apt_ensure python3
        fi
    fi
    #UPDATE=1 apt_ensure curl tmux
    UPDATE=1 apt_ensure curl
}

install_go(){
    __doc__="
    References:
        # CHeck for new versions here
        https://go.dev/dl

    Ignore:
        # Logic to scrape the download table and help populate our known hashes
        import bs4
        from packaging.version import parse as Version
        import pandas as pd
        from bs4 import BeautifulSoup
        import requests
        url = 'https://go.dev/dl'
        got = requests.request('get', url)
        print(got.text)
        soup = BeautifulSoup(got.text, 'html.parser')
        for item in soup.find_all(name='table'):
            if 'downloadtable' in item.attrs.get('class', []):
                if 'id' not in item.parent.parent.attrs:
                    continue
                raise Exception
                go_version = Version(item.parent.parent.attrs['id'].replace('go', ''))
                if go_version < Version('1.17'):
                    continue
                print('=====')
                print(go_version)
                print('=====')
                table = pd.read_html(str(item))[0]
                subtable = table
                subtable = subtable[subtable['Kind'] == 'Archive']
                subtable = subtable[subtable['OS'] == 'Linux']
                for _, row in subtable.iterrows():
                    dq, sq = chr(34), chr(39)
                    go_key = row['File name'].replace('.tar.gz', '')
                    hashid = row['SHA256 Checksum']
                    print(f'[{dq}{go_key}-sha256{dq}]={dq}{hashid}{dq}')
    "
    ARCH="$(dpkg --print-architecture)"
    echo "ARCH = $ARCH"
    GO_VERSION="1.22.4"
    OS_KEY=linux
    GO_KEY=go${GO_VERSION}.${OS_KEY}-${ARCH}
    URL="https://go.dev/dl/${GO_KEY}.tar.gz"

    STAGING_DPATH="$HOME/temp/setup-go/go-${GO_VERSION}"
    mkdir -p "$STAGING_DPATH"

    declare -A GO_KNOWN_HASHES=(
        ["go1.22.4.linux-amd64-sha256"]="ba79d4526102575196273416239cca418a651e049c2b099f3159db85e7bade7d"
        ["go1.22.4.linux-arm64-sha256"]="a8e177c354d2e4a1b61020aca3562e27ea3e8f8247eca3170e3fa1e0c2f9e771"

        ["go1.22.2.linux-amd64-sha256"]="5901c52b7a78002aeff14a21f93e0f064f74ce1360fce51c6ee68cd471216a17"
        ["go1.22.2.linux-arm64-sha256"]="36e720b2d564980c162a48c7e97da2e407dfcc4239e1e58d98082dfa2486a0c1"

        ["go1.22.0.linux-amd64-sha256"]="f6c8a87aa03b92c4b0bf3d558e28ea03006eb29db78917daec5cfb6ec1046265"
        ["go1.22.0.linux-arm64-sha256"]="6a63fef0e050146f275bf02a0896badfe77c11b6f05499bb647e7bd613a45a10"

        ["go1.19.5.linux-386-sha256"]="f68331aa7458a3598060595f5601d5731fd452bb2c62ff23095ddad68854e510"
        ["go1.19.5.linux-amd64-sha256"]="36519702ae2fd573c9869461990ae550c8c0d955cd28d2827a6b159fda81ff95"
        ["go1.19.5.linux-arm64-sha256"]="fc0aa29c933cec8d76f5435d859aaf42249aa08c74eb2d154689ae44c08d23b3"
        ["go1.19.5.linux-armv6l-sha256"]="ec14f04bdaf4a62bdcf8b55b9b6434cc27c2df7d214d0bb7076a7597283b026a"
        ["go1.19.5.linux-ppc64le-sha256"]="e4032e7c52ebc48bad5c58ba8de0759b6091d9b1e59581a8a521c8c9d88dbe93"
        ["go1.19.5.linux-s390x-sha256"]="764871cbca841a99a24e239b63c68a4aaff4104658e3165e9ca450cac1fcbea3"

        ["go1.18.10.linux-386-sha256"]="9249551992c9518ec8ce6690d32206f12ed9122e360407f7e7ab9a6adc627a9b"
        ["go1.18.10.linux-amd64-sha256"]="5e05400e4c79ef5394424c0eff5b9141cb782da25f64f79d54c98af0a37f8d49"
        ["go1.18.10.linux-arm64-sha256"]="160497c583d4c7cbc1661230e68b758d01f741cf4bece67e48edc4fdd40ed92d"
        ["go1.18.10.linux-armv6l-sha256"]="e9f2f2361364c04a8f0d12228e4c5c2b870f4d1639ca92031c4013a95aa205be"
        ["go1.18.10.linux-ppc64le-sha256"]="761014290febf0e10dfeba44ec551792dad32270a11debee8ed4f30c5f3c760d"
        ["go1.18.10.linux-s390x-sha256"]="9755ab0460a04b535e513fac84db2e1ae6a197d66d3a097e14aed3b3114df85d"

        ["go1.17.5.linux-386-sha256"]="4f4914303bc18f24fd137a97e595735308f5ce81323c7224c12466fd763fc59f"
        ["go1.17.5.linux-amd64-sha256"]="bd78114b0d441b029c8fe0341f4910370925a4d270a6a590668840675b0c653e"
        ["go1.17.5.linux-arm64-sha256"]="6f95ce3da40d9ce1355e48f31f4eb6508382415ca4d7413b1e7a3314e6430e7e"
        ["go1.17.5.linux-armv6l-sha256"]="aa1fb6c53b4fe72f159333362a10aca37ae938bde8adc9c6eaf2a8e87d1e47de"
        ["go1.17.5.linux-ppc64le-sha256"]="3d4be616e568f0a02cb7f7769bcaafda4b0969ed0f9bb4277619930b96847e70"
        ["go1.17.5.linux-s390x-sha256"]="8087d4fe991e82804e6485c26568c2e0ee0bfde00ceb9015dc86cb6bf84ef40b"
    )
    EXPECTED_SHA256="${GO_KNOWN_HASHES[${GO_KEY}-sha256]}"
    echo "EXPECTED_SHA256 = $EXPECTED_SHA256"
    BASENAME=$(basename "$URL")
    DST="$STAGING_DPATH/$BASENAME"
    curl -LJ "$URL" -o "$DST"
    if echo "${EXPECTED_SHA256} $DST" | sha256sum --status -c ; then
        echo "checksum is ok"
    else
        echo "ERROR checksum is NOT the same"
    fi

    echo "Downloaded go archive to staging directory"
    ls -al "$STAGING_DPATH"

    #export INSTALL_PREFIX=/usr/local
    if [[ "$INSTALL_PREFIX" == "" ]]; then
        INSTALL_PREFIX=$HOME/.local
        echo "defaulting INSTALL_PREFIX = $INSTALL_PREFIX"
    fi
    mkdir -p "$INSTALL_PREFIX/bin"
    mkdir -p "$INSTALL_PREFIX/go"

    echo "Unpacking archive"
    tar -C "$STAGING_DPATH" -xzf "$STAGING_DPATH/$BASENAME"
    echo "Moving unpacked archive into a versioned install prefix"
    rm -rf "$INSTALL_PREFIX/go/go-${GO_VERSION}"
    mv -v "$STAGING_DPATH/go" "$INSTALL_PREFIX/go/go-${GO_VERSION}"

    # Add $INSTALL_PREFIX/go/bin to your path or make symlinks
    echo "Symlinking binaries into the main install bin"
    ln -sfv "$INSTALL_PREFIX/go/go-${GO_VERSION}/bin/go" "$INSTALL_PREFIX/bin/go"
    ln -sfv "$INSTALL_PREFIX/go/go-${GO_VERSION}/bin/gofmt" "$INSTALL_PREFIX/bin/gofmt"
}

lookup_new_hash(){
    __doc__="
    Helper to build known hash table faster

    VERISON=v0.38.0

    lookup_new_hash v0.38.0
    "
    VERISON=$1
    PLATFORMS=(
        linux-arm64
        linux-amd64
    )
    for PLATFORM in "${PLATFORMS[@]}"; do
        KEY=kubo_${VERISON}_${PLATFORM}.tar.gz.sha512
        HASH_VALUE=$(curl -L "https://dist.ipfs.tech/kubo/${VERISON}/$KEY" 2>/dev/null |  awk '{print $1}')
        echo "[\"${KEY}\"]=\"$HASH_VALUE\""
    done
}

generate_ipfs_hash_lines() {
    IPFS_VERSION="v0.43.1"
    #local ARCH FILENAME URL CONTENT HASH

    for ARCH in amd64 arm64 riscv64; do
        FILENAME="kubo_${IPFS_VERSION}_linux-${ARCH}.tar.gz"
        URL="https://github.com/ipfs/kubo/releases/download/${IPFS_VERSION}/${FILENAME}.sha512"

        CONTENT="$(curl -fsSL "$URL")" || return 1
        HASH="${CONTENT%%[[:space:]]*}"

        if [[ ! "$HASH" =~ ^[[:xdigit:]]{128}$ ]]; then
            echo "Invalid SHA-512 for $FILENAME" >&2
            return 1
        fi

        printf '        ["%s.sha512"]="%s"\n' "$FILENAME" "$HASH"
    done
}


install_ipfs(){
    __doc__="
    Install or upgrade IPFS

    source ~/local/init/setup_ipfs.sh
    install_ipfs

    References:
        https://dist.ipfs.tech/#kubo
        https://dist.ipfs.io/kubo/
        https://dist.ipfs.tech/kubo/v0.29.0/
        https://dist.ipfs.tech/kubo/v0.38.0/
    "

    # IPFS itself
    mkdir -p "$HOME/temp/setup-ipfs"
    # shellcheck disable=SC2164
    cd "$HOME/temp/setup-ipfs"

    export INSTALL_PREFIX=$HOME/.local

    ARCH="$(dpkg --print-architecture)"
    echo "ARCH = $ARCH"
    #IPFS_VERSION="v0.29.0"
    IPFS_VERSION="v0.43.1"
    #IPFS_KEY=kubo_${IPFS_VERSION}_linux-${ARCH}
    IPFS_KEY=kubo_${IPFS_VERSION}_linux-${ARCH}.tar.gz

    #URL="https://dist.ipfs.tech/kubo/${IPFS_VERSION}/${IPFS_KEY}"
    URL="https://github.com/ipfs/kubo/releases/download/${IPFS_VERSION}/${IPFS_KEY}"

    #IPFS_KEY=go-ipfs_${IPFS_VERSION}_linux-${ARCH}
    #URL="https://dist.ipfs.io/go-ipfs/${IPFS_VERSION}/${IPFS_KEY}.tar.gz"
    #declare -A IPFS_KNOWN_HASHES=(
    #    ["go-ipfs_v0.12.0-rc1_linux-arm64-sha512"]="730c9d7c31f5e10f91ac44e6aa3aff7c3e57ec3b2b571e398342a62d92a0179031c49fc041cd063403147377207e372d005992fee826cd4c4bba9b23df5c4e0c"
    #    ["go-ipfs_v0.12.0-rc1_linux-amd64-sha512"]="b0f913f88c515eee75f6dbf8b41aedd876d12ef5af22762e04c3d823964207d1bf314cbc4e39a12cf47faad9ca8bbbbc87f3935940795e891b72c4ff940f0d46"
    #    ["go-ipfs_v0.13.0_linux-arm64-sha512"]="90c695eedd7e797b9200c91698ef1a6577057fa1774b8afaa4dcf8e6c9580baa323acef25cc25b70e0591954e049f5cd7ddc0ad12274f882fe3e431bb6360c0b"
    #    ["go-ipfs_v0.13.0_linux-amd64-sha512"]="40c3f69af9e7a72fa9836ba87cd471c82194bd64cf4a9cedfd730ab457b7f2a4ede861a2cfcb936e232e690fd26ef398d88e3ca55e1ec57795bf0bb8aae62a78"
    #)

    declare -A IPFS_KNOWN_HASHES=(
        ["kubo_v0.29.0_linux-amd64-sha512"]="2df5191393e0dee5e7a6f301d56a3f9d19041dd4076bb78483af042fed3b107a08968c6853b5b84f3699139b1527556f9c812e6924ea079e8be5909dc77fe65b"
        ["kubo_v0.29.0_linux-arm64-sha512"]="40703f884caa717c24d95867facb23d485ca5d7f41a93c60e33c5adbdb67375159b5e3aa76daaebb61b7d0b10498154f6b23acc2f260a34e036f852df7e588d7"

        ["kubo_v0.36.0_linux-arm64.tar.gz.sha512"]="9579aed503c71da98d98a3212ea3216ca07cab36368e0ae88372c2a6f240322d26a2ac88784fc6ee7801b87b50f884673e2868df94aa5c9a5bcb6b9569378bc0"
        ["kubo_v0.36.0_linux-amd64.tar.gz.sha512"]="bde93def3fbae2b86115efca8cbf82ecbe9fc11fcad6c24c204c37e717017ff143cc52987a0f57006561dc9c3fae3cc08e2898fb0bd55a5b70b75e61280df7f5"
        ["kubo_v0.37.0_linux-arm64.tar.gz.sha512"]="6c59d4565de41ebbc69ecc8e2d8fa87c49d47f05073a9cf6ba9cae0958aaa53c7bc9f7d3c58bd221e96013f5f0c0ecca99d1f7a03f90acb61a277c7d39a0f076"
        ["kubo_v0.37.0_linux-amd64.tar.gz.sha512"]="b9243e8be52377fc934aedc66161bd51e7c49d1d52678b127b910e5654fa453983a070918e345d8e57e509f1f8c82574f59148d145d23b35d04bb20fed20f5b6"
        ["kubo_v0.38.0_linux-arm64.tar.gz.sha512"]="69ac33a8b967537c6820594fd65999331f210f4895e87fb9e684637b7d0c457fe1b9ebddce650685594a0a478a432ef0ac422d9b6b908cc960f83318b1d58bb4"
        ["kubo_v0.38.0_linux-amd64.tar.gz.sha512"]="6bb1d18cdf46451b7e5de77e61010ab23754b8d3e4adb4743ae900c75e700f146d8b8adf2b14cb43fe9bf3a7ae1482ce565df533e80a91ed510d6040e63caf91"

        ["kubo_v0.39.0_linux-arm64.tar.gz.sha512"]="b4f61e3bea7a310e3089eb42da83c92290478d326b56a4c0369913430b1e9e836be55f3f92ba673544af1b8a7904f7a76791cd7f79ec2b9b5fb9e1f671c01f4d"
        ["kubo_v0.39.0_linux-amd64.tar.gz.sha512"]="b23d2a7a3a0a4ee43028866a5259ba4521aa424a6c33b95e4d4e00ac3fa3829d9a49ed70fec6700d514238cc8e2befcb10ab99130ecbf1ff3743edb52a860cc8"

        ["kubo_v0.41.0_linux-amd64.tar.gz.sha512"]="5c0f3dba6d29d30e3f3cfdbf7f7b05c228167d21211207b9c17a106f5c846d33895cd42a618eed989073b48af4a870df7f1f6c86a052796b02ea79767b66e4ef"
        ["kubo_v0.41.0_linux-arm64.tar.gz.sha512"]="443a205d97dad590a6828e6ce994421b4fd6fa55feb9173c79b7b533b9d2c39646f0bfe2b9bcc3c6e25fe7876eae335586fddcfeefd48b2beb48c522d9713032"
        ["kubo_v0.41.0_linux-riscv64.tar.gz.sha512"]="c850346ac0fdc18a3aa9f1b6baf70d0a45ef13f2693e65027c5a6a1346a555238e344e4ba7de0455721ca9ec49cd26b84cf9234166a9efdc2996c8323e6a1c71"
        ["kubo_v0.43.1_linux-amd64.tar.gz.sha512"]="ff53b2428794fc8cca39505d28c15b4cceaef4b90a09284f291f611fcdc8c06399690575fc89cbd4d85ef71f3652581296c6f2e710386f887c8edf36b6e89d71"
        ["kubo_v0.43.1_linux-arm64.tar.gz.sha512"]="70f082584651ef78fb5b07448be53bb0adf141aadcb7eea15ffa59bd9ca78fed46781c2cf5915b3528c591052f97486067fedb0a7a1415abd5bfd44942921501"
        ["kubo_v0.43.1_linux-riscv64.tar.gz.sha512"]="c53bea5f0f71b6e42239a239bc6d27044f4402724a0150d2875bd2d89429646301afc089678a18383c094e75fcd5e73ee7ac2936d524d5a9e7a5631438cbde26"

        ["kubo_v0.43.1_linux-amd64.tar.gz.sha512"]="ff53b2428794fc8cca39505d28c15b4cceaef4b90a09284f291f611fcdc8c06399690575fc89cbd4d85ef71f3652581296c6f2e710386f887c8edf36b6e89d71"
        ["kubo_v0.43.1_linux-arm64.tar.gz.sha512"]="70f082584651ef78fb5b07448be53bb0adf141aadcb7eea15ffa59bd9ca78fed46781c2cf5915b3528c591052f97486067fedb0a7a1415abd5bfd44942921501"
        ["kubo_v0.43.1_linux-riscv64.tar.gz.sha512"]="c53bea5f0f71b6e42239a239bc6d27044f4402724a0150d2875bd2d89429646301afc089678a18383c094e75fcd5e73ee7ac2936d524d5a9e7a5631438cbde26"

    )
    #DST=$(basename "$URL")
    #EXPECTED_SHA512="$EXPECTED_HASH"
    #curl "$URL" -o "$DST"
    #if echo "${EXPECTED_SHA512} $DST" | sha512sum --status -c ; then
    #    echo "checksum is ok"
    #else
    #    echo "ERROR checksum is NOT the same"
    #fi
    EXPECTED_HASH="${IPFS_KNOWN_HASHES[${IPFS_KEY}.sha512]}"
    BASENAME=$(basename "$URL")
    echo "EXPECTED_HASH = $EXPECTED_HASH"
    echo "BASENAME = $BASENAME"
    echo "URL = $URL"
    curl_verify_hash "$URL" "$BASENAME" "$EXPECTED_HASH" sha512sum "-fL --retry 3"

    echo "BASENAME = $BASENAME"
    #rm -rf-ipfs/ipfs
    tar -xvzf "$BASENAME"

    # TODO: stop and start the IPFS service before upgrade
    sudo systemctl stop ipfs
    #sudo systemctl stop ipfs-cluster
    cp kubo/ipfs "$INSTALL_PREFIX/bin"
    #sudo systemctl start ipfs-cluster
    ipfs --version

    # Might need to start the daemon manually once to do any upgrades
    # (ensure the IPFS_PATH is set correctly)
    ipfs daemon

    sudo systemctl start ipfs
}


_scrape_ipfs_version_info(){
    # Use to generate the declared known hash table
    pip install beautifulsoup4
    __doc__='
    import requests
    import json
    base_url = "https://dist.ipfs.io/kubo"
    resp = requests.get(base_url + "/versions")
    versions = [v for v_ in resp.text.split("\n") if (v:= v_.strip())]
    from distutils.version import LooseVersion
    min = LooseVersion("v0.11.0")
    export_versions = []
    for ver in versions:
        if LooseVersion(ver) > min:
            export_versions.append(ver)

    print(export_versions)
    table = []
    for ver in export_versions:
        dist_url = base_url + f"/{ver}/dist.json"
        dist_resp_fpath = ub.grabdata(dist_url, fname=ub.hash_data(dist_url) + ".json", expires=1000)
        dist_data = json.loads(ub.Path(dist_resp_fpath).read_text())
        #data = dist_resp.json()

        dist_data["releaseLink"]
        for plat_name, items in dist_data["platforms"].items():
            for arch_name, arch_info in items["archs"].items():
                arch_info["cid"]
                full_url = base_url + "/" + arch_info["link"]
                hash = arch_info["sha512"]
                arch_info["full_url"] = full_url
                arch_info["plat_name"] = plat_name
                arch_info["arch"] = arch_name
                table.append(arch_info)

    for arch_info in table:
        name = arch_info["link"].lstrip("/")
        sha = arch_info["sha512"]
        if arch_info["plat_name"] in {"linux"}:
            if arch_info["arch"] in {"amd64", "arm64"}:
                line = f""" ["{name}"]="{sha}" """.strip()
                print(line)
    '
}


initialize_ipfs(){
    __doc__="

    In addition to these steps, to get the IPFS node online we need to:
        (1) give the machine a static IP on your local (router) network
        (2) Forward port 4001 to your machine

    "
    # That should install IPFS now, lets set it up

    # https://github.com/lucas-clemente/quic-go/wiki/UDP-Receive-Buffer-Size
    # Optional: Increase max buffer size to 2.5MB
    #if [ "$(whoami)" == "root" ]; then
    #    sysctl -w net.core.rmem_max=2500000
    #else
    #    sudo sysctl -w net.core.rmem_max=2500000
    #fi

    # To run a node you have to start the ipfs daemon (we can do it in tmux)
    # You will also need to ensure port 4001 is open
    # TODO: test if daemon already running
    # TODO: use systemctl instead
    #tmux new-session -d -s "ipfs_daemon" "ipfs daemon"

    # Maybe server is not the best profile?
    # https://docs.ipfs.io/how-to/command-line-quick-start/#prerequisites
    #ipfs init --profile server
    #ipfs init --profile badgerds
    ipfs init --profile lowpower

    sudo systemctl start ipfs
    systemctl status ipfs --no-pager

    ## Swarm wont work until the daemon is running, so retry until it works
    #max_retry=60
    #counter=0
    #COMMAND="ipfs swarm peers"
    #until $COMMAND
    #do
    #   sleep 5
    #   # https://unix.stackexchange.com/questions/168354/can-i-see-whats-going-on-in-a-tmux-session-without-attaching-to-it/168384
    #   # check whats going on with the deamon
    #   tmux capture-pane -pt "ipfs_daemon" -S -10
    #   [[ counter -eq $max_retry ]] && echo "Failed!" && exit 1
    #   echo "Trying again. Try #$counter"
    #   ((counter++))
    #done

    # Quick test that we can look at the IPFS README
	ipfs cat /ipfs/QmQPeNsJPyVWPFDVHb77w8G42Fvo15z4bG2X8D2GhfbSXc/readme

    # Stop the IPFS daemon
    tmux kill-session -t "ipfs_deamon"
}


write_local_ipfs_config_jojo(){
    # setup environs for specific machines
    #
    source ~/local/init/utils.sh
    if [[ "$HOSTNAME" == "jojo" ]]; then
        _WRITE_TEXT='
        export INSTALL_PREFIX=$HOME/.local
        export IPFS_PATH=/flash/ipfs
        export IPFS_EXE=$INSTALL_PREFIX/bin/ipfs
        '
    elif [[ "$HOSTNAME" == "ipfs" ]]; then
        _WRITE_TEXT='
        export INSTALL_PREFIX=/usr/bin/local
        export IPFS_PATH=/data/ipfs
        export IPFS_EXE=$INSTALL_PREFIX/bin/ipfs
        '
    else
        _WRITE_TEXT='
        export INSTALL_PREFIX=$HOME/.local
        export IPFS_PATH=/data/ipfs
        export IPFS_EXE=$INSTALL_PREFIX/bin/ipfs
        '
    fi
    _WRITE_PATH="$HOME/ipfs_environs"
    echo "$_WRITE_TEXT"

    writeto "$_WRITE_PATH" "$_WRITE_TEXT"
}

install_ipfs_service(){
    __doc__="
    Installing a service to run the IPFS daemon requires sudo

    Usage:
        source ~/local/init/setup_ipfs.sh
        install_ipfs_service
    "
    # https://gist.github.com/pstehlik/9efffa800bd1ddec26f48d37ce67a59f
    # https://www.maxlaumeister.com/u/run-ipfs-on-boot-ubuntu-debian/
    # https://linuxconfig.org/how-to-create-systemd-service-unit-in-linux#:~:text=There%20are%20basically%20two%20places,%2Fetc%2Fsystemd%2Fsystem%20.
    SERVICE_DPATH=/etc/systemd/system
    SERVICE_FPATH=$SERVICE_DPATH/ipfs.service
    IPFS_EXE=$(which ipfs)

    source ~/ipfs_environs

    # TODO: This will depend on how you initialized IPFS
    #IPFS_PATH=/data/ipfs
    #IPFS_PATH=$HOME/.ipfs

    echo "IPFS_EXE = $IPFS_EXE"
    echo "SERVICE_FPATH = $SERVICE_FPATH"
    echo "IPFS_PATH = $IPFS_PATH"

    sudo systemctl stop ipfs
    sudo systemctl disable ipfs

    sudo_writeto $SERVICE_FPATH "
        [Unit]
        Description=IPFS daemon
        After=network.target
        Wants=network-online.target

        [Service]
        Type=simple
        User=$USER
        Group=$USER
        Environment=\"IPFS_PATH=$IPFS_PATH\"

        ExecStart=${IPFS_EXE} daemon

        Restart=always
        RestartSec=5s

        [Install]
        WantedBy=multiuser.target
        "

    # Note: can add "--mount" to ExecStart if you
    # Want to mount ipfs via fuse
    #
    sudo systemctl daemon-reload
    sudo systemctl enable ipfs
    sudo systemctl start ipfs
    sudo systemctl status ipfs
}


install_ipfs_watchdog() {
# 0) Vars
SERVICE_NAME=ipfs
SYSTEM_UNIT="${SERVICE_NAME}.service"
HC_BASE="${SERVICE_NAME}-healthcheck"
HC_SCRIPT="/usr/local/sbin/${HC_BASE}.sh"
HC_SERVICE="/etc/systemd/system/${HC_BASE}.service"
HC_TIMER="/etc/systemd/system/${HC_BASE}.timer"

# 1) Get the IPFS service user
IPFS_USER="$(systemctl show "$SYSTEM_UNIT" -p User --value)"
echo "IPFS user: $IPFS_USER"

# 2) Stop/disable any old/broken units
sudo systemctl disable --now "${HC_BASE}.timer" 2>/dev/null || true
sudo systemctl stop "${HC_BASE}.service" 2>/dev/null || true

# 3) Install the healthcheck script
sudo install -m 0755 -o root -g root /dev/stdin "$HC_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
SYSTEM_UNIT="$SYSTEM_UNIT"
IPFS_USER="$IPFS_USER"
if su - "\$IPFS_USER" -c 'ipfs id >/dev/null 2>&1'; then
  exit 0
fi
echo "[ipfs-watchdog] health check failed for \$SYSTEM_UNIT; attempting restart..."
/bin/systemctl restart "\$SYSTEM_UNIT" || true
EOF

# 4) Write the service (simple ExecStart, no tricky quoting)
sudo tee "$HC_SERVICE" >/dev/null <<EOF
[Unit]
Description=Health check for $SYSTEM_UNIT
Requires=$SYSTEM_UNIT
After=$SYSTEM_UNIT

[Service]
Type=oneshot
User=root
ExecStart=$HC_SCRIPT

[Install]
WantedBy=multi-user.target
EOF

# 5) Write the timer (5 minutes; change if you want 12h etc.)
sudo tee "$HC_TIMER" >/dev/null <<EOF
[Unit]
Description=Run $SERVICE_NAME IPFS health check every 12 hours

[Timer]
OnBootSec=2m
OnUnitActiveSec=720m
Unit=$(basename "$HC_SERVICE")

[Install]
WantedBy=timers.target
EOF

# 6) Reload and enable
sudo systemctl daemon-reload
sudo systemctl enable --now "$(basename "$HC_TIMER")"

# 7) Verify
systemctl status "$(basename "$HC_TIMER")" --no-pager
systemctl cat "$(basename "$HC_SERVICE")"

}


make_swapfile(){
    # On a rasbperry pi, a swapfile might be helpful
    sudo fallocate -l 8G /swapfile
    sudo chmod 600 /swapfile
    sudo mkswap /swapfile
    sudo swapon /swapfile

    # Make permanent
    echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
}


install_ipfs_cluster(){
    __doc__="
    Downloads and installs the IPFS cluster binaries

    References:
        https://cluster.ipfs.io/documentation/deployment/setup/
    "
    # shellcheck disable=SC1090
    source ~/local/init/utils.sh
    mkdir -p "$HOME/temp/setup-ipfs-cluster"
    # shellcheck disable=SC2164
    cd "$HOME/temp/setup-ipfs-cluster"

    ARCH="$(dpkg --print-architecture)"
    IPFS_CLUSTER_VERSION="v0.14.4"

    EXE_NAME=ipfs-cluster-ctl
    KEY=${EXE_NAME}_${IPFS_CLUSTER_VERSION}_linux-${ARCH}
    URL="https://dist.ipfs.io/${EXE_NAME}/${IPFS_CLUSTER_VERSION}/$KEY.tar.gz"
    declare -A KNOWN_HASHES=(
        ["ipfs-cluster-ctl_v0.14.4_linux-arm64-sha512"]="2c8d2d5023c4528a902889b33a7e52fd71261f34ada62999d6a8fe3910d652093a95320693f581937d8509ccb07ff5b9501985e0262a67c12e64419fa49e4339"
        ["ipfs-cluster-ctl_v0.14.4_linux-amd64-sha512"]="454331518c0d67319c873c69b7fceeab06cbe4bb926cecb16cc46da86be79d56f63b7100b9ccba5a9c6e99722e27446e33623d7191f3b09c6faed4c36c15204a"
    )
    EXPECTED_HASH="${KNOWN_HASHES[${KEY}-sha512]}"
    BASENAME=$(basename "$URL")
    curl_verify_hash "$URL" "$BASENAME" "$EXPECTED_HASH" sha512sum

    EXE_NAME=ipfs-cluster-service
    KEY=${EXE_NAME}_${IPFS_CLUSTER_VERSION}_linux-${ARCH}
    URL="https://dist.ipfs.io/${EXE_NAME}/${IPFS_CLUSTER_VERSION}/$KEY.tar.gz"
    declare -A KNOWN_HASHES=(
        ["ipfs-cluster-service_v0.14.4_linux-arm64-sha512"]="79129b6cc94d36a9921f8e07e207ee13336c89a245a44b075b0ada50b72796b31a7e90bf15171e355e0a1e08cc55e40e67376f813016d678f5a7d007327ffd04"
        ["ipfs-cluster-service_v0.14.4_linux-amd64-sha512"]="430dbbab5c651fcf99ae9b122fc663cdb5785e51e8dc6c2381b0b82e5f963c5945f9c1c10781d50a5aeac675dc3bbf783b2e03b8c3d5fb5e94804cb2c2efcc9f"
    )
    EXPECTED_HASH="${KNOWN_HASHES[${KEY}-sha512]}"
    BASENAME=$(basename "$URL")
    curl_verify_hash "$URL" "$BASENAME" "$EXPECTED_HASH" sha512sum


    EXE_NAME=ipfs-cluster-follow
    KEY=${EXE_NAME}_${IPFS_CLUSTER_VERSION}_linux-${ARCH}
    URL="https://dist.ipfs.io/${EXE_NAME}/${IPFS_CLUSTER_VERSION}/$KEY.tar.gz"
    declare -A KNOWN_HASHES=(
        ["ipfs-cluster-follow_v0.14.4_linux-arm64-sha512"]="136fe71f0df0dd44b5ac3e97db8529399dfa84e18fb7b15f16120503dcb44b339e55263a264d1c3ff4bd693c68bcfe5bc208b4b37aa29402fb545256ab06eb88"
        ["ipfs-cluster-follow_v0.14.4_linux-amd64-sha512"]="22ac2f2a89693c715be5f8a528c89def7c54abc3a3256a85468730c974831dff2e0a21ea489d66c0457f61e7e76d948614c99794333cb8a0dabf3e4a04f74ef8"
    )
    EXPECTED_HASH="${KNOWN_HASHES[${KEY}-sha512]}"
    BASENAME=$(basename "$URL")
    curl_verify_hash "$URL" "$BASENAME" "$EXPECTED_HASH" sha512sum

    tar -xvzf "ipfs-cluster-ctl_v0.14.4_linux-${ARCH}.tar.gz"
    tar -xvzf "ipfs-cluster-follow_v0.14.4_linux-${ARCH}.tar.gz"
    tar -xvzf "ipfs-cluster-service_v0.14.4_linux-${ARCH}.tar.gz"

    [ "$INSTALL_PREFIX" != "" ] || (echo "need to set INSTALL_PREFIX" && false)

    #INSTALL_PREFIX="$HOME/.local"
    mkdir -p "$INSTALL_PREFIX/bin"
    cp -v -- */ipfs-cluster-* "$INSTALL_PREFIX/bin"
}


install_ipfs_cluster_service(){
    __doc__="
    Installing a service to run the IPFS daemon requires sudo

    Usage:
        source ~/local/init/setup_ipfs.sh
    "
    # https://gist.github.com/pstehlik/9efffa800bd1ddec26f48d37ce67a59f
    # https://www.maxlaumeister.com/u/run-ipfs-on-boot-ubuntu-debian/
    # https://linuxconfig.org/how-to-create-systemd-service-unit-in-linux#:~:text=There%20are%20basically%20two%20places,%2Fetc%2Fsystemd%2Fsystem%20.
    SERVICE_DPATH=/etc/systemd/system
    SERVICE_FPATH=$SERVICE_DPATH/ipfs-cluster.service
    SERVICE_EXE=$(which ipfs-cluster-service)
    SERVICE_COMMAND="${SERVICE_EXE} daemon"

    # TODO: This will depend on how you initialized IPFS
    #IPFS_PATH=/data/ipfs
    #IPFS_PATH=$HOME/.ipfs

    echo "SERVICE_FPATH = $SERVICE_FPATH"
    echo "SERVICE_COMMAND = $SERVICE_COMMAND"
    echo "IPFS_CLUSTER_PATH = $IPFS_CLUSTER_PATH"

    sudo_writeto $SERVICE_FPATH "
        [Unit]
        Description=IPFS Cluster daemon
        After=network.target
        [Service]
        Environment=\"IPFS_CLUSTER_PATH=$IPFS_CLUSTER_PATH\"
        User=$USER
        ExecStart=${SERVICE_COMMAND}
        [Install]
        WantedBy=multiuser.target
        "
    #sudo systemctl daemon-reload
    sudo systemctl start ipfs-cluster
    systemctl status ipfs-cluster
    #sudo systemctl stop ipfs-cluster
}


init_ipfs_cluster(){
    __doc__="
    Simple configuration of IPFS cluster

    source ~/local/init/setup_ipfs.sh

    References:
        https://cluster.ipfs.io/documentation/deployment/setup/
    "

    #export IPFS_PATH=/data/ipfs

    # The online docs aren't entirely clear what is going on here My thought is
    # that you initialize a "root peer" once, which gives you and ID and then
    # you need to init other members of the cluster (with full permissions) by
    # passing along that root info.
    ipfs-cluster-service init --consensus crdt


    # Followers should not need that root info.
}

start_ipfs_cluster(){

    # https://cluster.ipfs.io/documentation/deployment/bootstrap/
    ### probably needs to make a service for this:
    ipfs-cluster-service daemon
}


pin_my_shit(){
    # Quicker test
    ipfs pin add QmWhKBAQ765YH2LKMQapWp7mULkQxExrjQKeRAWNu5mfBK --progress

    # Pin my shit (15GB might take awhile)
    #tmux new-session -d -s "ipfs_pin" "ipfs pin add QmNj2MbeL183GtPoGkFv569vMY8nupUVGEVvvvqhjoAATG --progress"
    ipfs pin add QmaPPoPs7wXXkBgJeffVm49rd63ZtZw5GrhvQQbYrUbrYL --progress

    # High level analysis subdir
    ipfs ls QmbvEN1Ky3MGGBVDwyMBZvdUCFi1WvfdzkTzgtE7sAvW9B

    # Should be possible to viz a single image without too much DL time
    ipfs get QmWpFhhLfXhWhnYdCJP6pE8E8obFceYTa7XZyc2Dkk9AaZ -o scat_scatterplot.png && eog scat_scatterplot.png
    ipfs get QmVnDcQdcB59yt8e6ky49MnNCCuMNbSjyFkwRBM4bDysBq -o viz_align_process.png  && eog viz_align_process.png
}


setup_lotus_filecoin(){
    sudo apt install mesa-opencl-icd ocl-icd-opencl-dev gcc git bzr jq pkg-config curl clang build-essential hwloc libhwloc-dev wget -y && sudo apt upgrade -y

    git clone https://github.com/filecoin-project/lotus.git "$HOME"/code/lotus
    # shellcheck disable=SC2164
    cd ~/code/lotus/
    git checkout v1.15.1

    # Building for the mainnet
    make clean all #mainnet

    # Current version has no PREFIX support, we have to install into /usr/local
    # https://github.com/filecoin-project/lotus/discussions/8499
    sudo make install

    # shellcheck disable=SC1090
    source ~/local/init/utils.sh
    tmux_spawn "FULLNODE_API_INFO=wss://api.chain.love lotus daemon --lite"

    # Generate a new wallet
    FILECOIN_WALLET_ADDRESS=$(lotus wallet new)
    echo "FILECOIN_WALLET_ADDRESS = $FILECOIN_WALLET_ADDRESS"
    # This public address for me is f1pd7drg3lw5rnfay3hyfojb4dc2tqjytzbmwv2ty
    lotus wallet list

    # Do whatever you need to do to load a super secret place to store your
    # private keys. This is money. Do more than transcrypt protection.
    load_secrets
    mount_super_secrets
    echo "$SUPER_SECRET_DPATH"
    mkdir -p "$SUPER_SECRET_DPATH/coins/filecoin"
    lotus wallet export "$FILECOIN_WALLET_ADDRESS" > "$SUPER_SECRET_DPATH/coins/filecoin/filecoin_$FILECOIN_WALLET_ADDRESS.key"
    dismount_super_secrets

    # Need to get a "DataCap" by connecting an establish github account
    # to
    # For me, the verified message I got for my first data cap is here
    # https://filfox.info/en/message/bafy2bzacea4xbidxeycalqw73ef4mj4ekqrpyeisw5avfcpo4grmdpgh7ecim

    # We are going to start a deal to

    # Find a few storage providers on https://plus.fil.org/miners and import their client ids

    # We have an IPFS directory we can use
    Qmd4PzLWTZiawH1W3VzoAbkyh9hCopjqSVAddYF8PrYBfE
    bafybeieomldhqd2iehx6bgtnkwznw2q3ozzjlu5pkkmjjmintp2fer4koq

    ipfs cid base32 Qmd4PzLWTZiawH1W3VzoAbkyh9hCopjqSVAddYF8PrYBfE
    ipfs cid base32 bafybeieomldhqd2iehx6bgtnkwznw2q3ozzjlu5pkkmjjmintp2fer4koq

    ipfs cid format -v 1 -b base32 Qmd4PzLWTZiawH1W3VzoAbkyh9hCopjqSVAddYF8PrYBfE

    # to use existing IPFS data we need to specify a lotus config:
    # https://lotus.filecoin.io/tutorials/lotus/import-data-from-ipfs/
    sed -ie 's|#*UseIpfs.*|UseIpfs=true|g' ~/.lotus/config.toml
    lotus client deal

    lotus client list-deals --show-failed
    lotus client list-deals

    lotus client list-transfers

    # Specify the CID: Qmd4PzLWTZiawH1W3VzoAbkyh9hCopjqSVAddYF8PrYBfE
    # Specify duration in days: 180
    # Specify miner ids f01652333 f015927 f01278 f071624

    # Results:
    #Deal (f01652333) CID: bafyreiczjybwrnnq2it3jyayhyxq6j52m7xxnwa76nkzghbb46axx3xnry
    #Deal (f015927) CID: bafyreiekudp5avm23hzxozdzabzq6augoxf2dnz3mjie46kng7qjzi3uky
    #Deal (f01278) CID: bafyreiegvbeyoh5ad3mvei5c33ch5bhsqqudd7v6hn2kauxehrjca7762q
    #Deal (f071624) CID: bafyreig2sx3knejoef6xbrsztuyvihog5przpvol6qfxt5fesmxpdf6er4

    # or we can specify an environ
    #LOTUS_CLIENT_USEIPFS=true lotus client deal Qmd4PzLWTZiawH1W3VzoAbkyh9hCopjqSVAddYF8PrYBfE 180 f01652333
    #cd /home/joncrall/data/dvc-repos/shitspotter_dvc/assets/
    #lotus client import poop-2022-04-16-T135257
}


configure_ipfs_location(){
    # Move the IPFS folder to a data drive and symlink to the homedrive
    export IPFS_PATH=$HOME/.ipfs
    # For example...
    IPFS_STORAGE_DPATH=/data/ipfs

    sudo systemctl stop ipfs

    rsync -avprP "$HOME"/.ipfs "$IPFS_STORAGE_DPATH"

    # Symlink the default location to the storage loc
    mv "$IPFS_PATH" "$IPFS_PATH"-old
    ln -s "$IPFS_STORAGE_DPATH" "$IPFS_PATH"

    sudo systemctl start ipfs
    sudo systemctl status ipfs
}

main(){
    # Step 0: Ensure we have prereqs
    install_prereqs

    # Step 1: Ensure we have a go executable
    install_go

    # Step 2: Install IPFS itself
    install_ipfs

    # Step 3.1 init ipfs as a service
    install_ipfs_service

    # Step 3.2: Initialize IPFS
    initialize_ipfs

    # Step 3.5 test pinning
    ipfs pin add --name test_kwcoco_file.json QmWhKBAQ765YH2LKMQapWp7mULkQxExrjQKeRAWNu5mfBK --progress

    # Step 4 (optional): Pin my shit
    #pin_my_shit
}


install_client_only(){

    # Step 1: Ensure we have a go executable
    install_go

    install_ipfs

    ipfs init
}


install-ipfs-update(){
    # DEPRECATED, DO NOT USE
    # https://github.com/ipfs/ipfs-update
    # https://docs.ipfs.tech/how-to/ipfs-updater/
    curl -LJO https://dist.ipfs.tech/ipfs-update/v1.9.0/ipfs-update_v1.9.0_linux-arm.tar.gz
    tar -xvzf ipfs-update_v1.9.0_linux-arm.tar.gz

    wget https://dist.ipfs.tech/ipfs-update/v1.9.0/ipfs-update_v1.9.0_linux-amd64.tar.gz
    tar -xvzf ipfs-update_v1.9.0_linux-amd64.tar.gz

    export INSTALL_PREFIX=$HOME/.local
    mv ipfs-update/ipfs-update "$INSTALL_PREFIX"/bin/
    ipfs-update install latest

    #rm -rf ipfs-update
}

migration_tool(){
    wget https://dist.ipfs.tech/fs-repo-migrations/v2.0.2/fs-repo-migrations_v2.0.2_linux-amd64.tar.gz
    tar -xvzf fs-repo-migrations_v2.0.2_linux-amd64.tar.gz
    ./fs-repo-migrations/fs-repo-migrations
}

install-ipget(){
    # https://dist.ipfs.tech/#ipget
    curl -LJO https://dist.ipfs.tech/ipget/v0.9.1/ipget_v0.9.1_linux-amd64.tar.gz
    tar -xvzf ipget_v0.9.1_linux-amd64.tar.gz
    export INSTALL_PREFIX=$HOME/.local
    mv ipget/ipget "$INSTALL_PREFIX"/bin/
    rm -rf ipget

    ipget bafybeicydgguvhts4ejcnyausvw6sff453htpxp5tktcigdyy6hdkuovgy --progress
}

local_ipfs_mount(){
    __doc__="
    References:
        https://github.com/ipfs/kubo/blob/master/docs/fuse.md
    "
    sudo apt-get install fuse
    #sudo usermod -a -G fuse "$USER"

    sudo systemctl stop ipfs.service

    sudo mkdir /ipfs
    sudo mkdir /ipns
    sudo chown "$USER" /ipfs
    sudo chown "$USER" /ipns

    # MANUAL: Ensure the daemon is run with --mount as done in install_ipfs_service

    sudo systemctl start ipfs.service
    systemctl status ipfs.service

    #sudo systemctl stop ipfs.service


    # Case where fuse did not exist
    sudo addgroup fuse
    sudo usermod -G fuse -a "$USER"
    sudo chgrp fuse /etc/fuse.conf
    sudo chmod g+r  /etc/fuse.conf


}

ipfs_howto(){
    # Remove a pin
    ipfs pin rm QmPptXKFKi6oTJL3VeCNy5Apk8MJsHhCAAwVmegHhuRY83
    ipfs pin rm bafybeif2yoidrnrzbpofcdlvl33em5e6eoslk4ryb7pe6ployl7najdi7q
}

update_routing_strategy(){

    # Check if accelerated dht is on
    ipfs config --json Routing.AcceleratedDHTClient
    ipfs config --json Provide.DHT.SweepEnabled  || echo "not set"

    ## With 0.38.0 we can use the Sweeping DHT Provider
    ipfs config --json Provide.DHT.SweepEnabled true
    ipfs config --json Routing.AcceleratedDHTClient false
    sudo systemctl restart ipfs

}


check_ipfs_status(){
    __doc__="
    References:
        https://discuss.ipfs.tech/t/how-can-i-tell-if-my-ipfs-node-is-publicly-available/14237
        https://discuss.ipfs.tech/t/feasibility-for-self-hosting-scientific-datasets/17355
    "

    # Check if accelerated dht is on
    ipfs config --json Routing.AcceleratedDHTClient
    ipfs config --json Provide.DHT.SweepEnabled  || echo "not set"

    # Do we want to turn it on?
    # https://github.com/ipfs/kubo/issues/9990

    # Check your id
    ipfs id

    # Alternative single-output way to get the NodeID
    ipfs config --json Identity.PeerID

    # Force providing a CID
    ipfs routing provide --verbose bafybeie275n5f4f64vodekmodnktbnigsvbxktffvy2xxkcfsqxlie4hrm
    ipfs routing provide --verbose bafybeihuem7qz2djallypbb6bo5z7ojqnjz5s4xj6j3c4w4aztqln4tbzu
    ipfs routing provide --verbose bafybeicajf2tn7bttkcdhhj4un7alfjbgx5hdhn6rsi66mnipwmrksen3y
    ipfs routing provide --verbose -r bafybeih2r75jrkslgcs7b5orecbuypa5iohwnceeynr522ncwcbhi7nyr4
    ipfs routing provide --verbose bafybeibn3kmmz3ytrlmt2pwbifvcwv7veddoeuabtifgvztetilnav2gom


    # Quick status
    systemctl -l status ipfs.service --no-pager

    # Full service logs
    journalctl -u ipfs.service

    # Get your WAN IP Address
    WAN_IP_ADDRESS=$(curl ifconfig.me)
    echo "WAN_IP_ADDRESS = $WAN_IP_ADDRESS"

    # Check if node is visible to WAN
    # https://canyouseeme.org/
    # https://portchecker.co/canyouseeme


    # Check if the DHT has been initially populated
    ipfs stats dht

    # Check repo stats
    ipfs repo stat
}

setup_firewall(){
    sudo ufw status

    # Check ports currently in use:  sudo lsof -i -P -n | grep LISTEN
    # https://github.com/imthenachoman/How-To-Secure-A-Linux-Server#firewall-with-ufw-uncomplicated-firewall

    # ssh should be allowed
    sudo ufw allow "22/tcp" comment 'Allow SSH'

    # Add rules to allow IPFS traffic on port 4001
    sudo ufw allow in 4001/udp comment 'Public IPFS libp2p UDP swarm port'
    sudo ufw allow in 4001/tcp comment 'Public IPFS libp2p TCP swarm port'
    sudo ufw allow from 127.0.0.1 to 127.0.0.1 port 5001 proto tcp comment 'Private IPFS API'
    sudo ufw allow from 127.0.0.1 to 127.0.0.1 port 8080 proto tcp comment 'Protected IPFS Gateway + read only API subset'


    # optional: Allow local network access to the API and gateway
    # Get the first IP address from hostname -I
    # Assume /24 subnet (adjust if needed)
    LOCAL_IP=$(hostname -I | awk '{print $1}')
    ADDRESS=$(echo "$LOCAL_IP" | cut -d. -f1-3).0/24
    echo "ADDRESS = $ADDRESS"
    sudo ufw allow from "$ADDRESS" to any port 5001 proto tcp comment 'Allow local network to access IPFS API'
    sudo ufw allow from "$ADDRESS" to any port 8080 proto tcp comment 'Allow local network to access IPFS Gateway'

    # Also would need to modify ipfs config to allow external machines to see the address
    ipfs config Addresses.API --json '"/ip4/0.0.0.0/tcp/5001"'
    ipfs config Addresses.Gateway --json '"/ip4/0.0.0.0/tcp/8080"'

    # Change back to local only if needed
    ipfs config Addresses.API --json '"/ip4/127.0.0.1/tcp/5001"'
    ipfs config Addresses.Gateway --json '"/ip4/127.0.0.1/tcp/8080"'

    # Enable firewall if needed
    sudo ufw enable

    # https://docs.ipfs.tech/how-to/nat-configuration/#configuration-options
    #
    IPFS_PORT=4001
    WAN_IP_ADDRESS=$(curl ifconfig.me)
    echo "WAN_IP_ADDRESS = $WAN_IP_ADDRESS"

    echo "[
        \"/ip4/${WAN_IP_ADDRESS}/tcp/${IPFS_PORT}\",
        \"/ip4/${WAN_IP_ADDRESS}/udp/${IPFS_PORT}/quic\",
        \"/ip4/${WAN_IP_ADDRESS}/udp/${IPFS_PORT}/quic-v1\",
        \"/ip4/${WAN_IP_ADDRESS}/udp/${IPFS_PORT}/quic-v1/webtransport\",
    ]"
    echo "WAN_IP_ADDRESS = $WAN_IP_ADDRESS"
    ipfs config edit  # Manually add above lines
    ipfs config --json Addresses.AppendAnnounce

}

tweaks(){
    __doc__="
    https://github.com/quic-go/quic-go/wiki/UDP-Buffer-Sizes
    "
    # Original values on mojo       212992
    # Original value on toothbrush 2621440
    sysctl net.core.rmem_max
    sysctl net.core.wmem_max

    sudo sysctl -w net.core.rmem_max=2500000
    sudo sysctl -w net.core.wmem_max=2500000

    # To make numbers persist:
    printf '%s\n' \
        'net.core.rmem_max = 7500000' \
        'net.core.wmem_max = 7500000' \
        | sudo tee /etc/sysctl.d/90-kubo-udp.conf
}


check_pin_random_data(){
    RANDOM_SUFFIX=$(head -c128 /dev/random | sha512sum)
    echo "
    This is some random data
    Written on $(date) by $HOSTNAME
    $RANDOM_SUFFIX
    " > random_data.txt
    ipfs add --pin random_data.txt | tee "test_pin_job.log"
    NEW_CID=$(tail -n 1 test_pin_job.log | cut -d ' ' -f 2)
    echo "NEW_CID=$NEW_CID"

    PEER_ID=$(ipfs config --json Identity.PeerID)
    echo "PEER_ID=$PEER_ID"

    CHECK_URL="https://ipfs-check.on.fleek.co/?cid=${NEW_CID}&multiaddr=%2Fp2p%2F${PEER_ID}"
    echo "CHECK_URL = $CHECK_URL"


    NEW_CID=QmYxGEEr5K6SbT7hV9d4DJCGFhjJt1d2rSPrdQWB4Fjp9B
    QmNj2MbeL183GtPoGkFv569vMY8nupUVGEVvvvqhjoAATG

    NEW_CID=QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B

    # ipfs machine
    PEER_ID=12D3KooWPyQK2JEXnqK1QxiV9Y7bG3UsUQC5iQvDxn8bV1uqvsbi

    PEER_ID=12D3KooWMJxwdSsxYwyb6KCqHNpBcE2oM9HWz6yNkRHiavgQLsbr

    # jojo
    PEER_ID=12D3KooWCFcfiBevjQD42aRAELMUZXAGScRiN2NcAthokF4dMnVU
    CHECK_URL="https://ipfs-check.on.fleek.co/?cid=${NEW_CID}&multiaddr=%2Fp2p%2F${PEER_ID}"
    echo "CHECK_URL = $CHECK_URL"

    ipfs dht findprovs QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B
    ipfs cat QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B

    # ip4/172.100.113.212/tcp/4001

    # Check
    # http://ipfs.io/ipfs/QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B
    # https://ipfs-check.on.fleek.co/
    # https://pl-diagnose.on.fleek.co/#/diagnose/access-content?

    # If you have explicit port forwarding setup, you can try to reduce noise
    # in advertised addresses by disabling the nat port map.
    ipfs config --json 'Swarm.DisableNatPortMap' true
}


check_external_availability(){
    __doc__="
    Tools to check external availability

    https://ipfs-check.on.fleek.co
    https://pl-diagnose.on.fleek.co/#/diagnose/access-content

    "
    # Get this nodes peer-id
    PEER_ID=$(ipfs config --json Identity.PeerID)
    echo "PEER_ID=$PEER_ID"

    CID=bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y

    # FOR MOJO: Qmc4RtnxBt6Tf6XAMuFraoDND5ofAFGJ4yUKL1YPxoYWbS
    # FOR IPFS: QmdJhwGS7Y5hd2HoHLWV8sBHwTPadP89WQZxXFLCob74or

    # Generate URL to check its availability
    CHECK_URL="https://ipfs-check.on.fleek.co/?cid=${CID}&multiaddr=%2Fp2p%2F${PEER_ID}"
    echo "CHECK_URL = $CHECK_URL"

    ipfs routing findprovs QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B
    ipfs routing findprovs bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y
    ipfs cat QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B

    # It might help downloads if your seeding node makes an announcement
    ipfs routing provide bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y

    # ip4/172.100.113.212/tcp/4001
    # Check
    # http://ipfs.io/ipfs/QmaRssZfmkya5LX53hoyxHgk4RzTvo9grUCcR412xCva4B
    # https://ipfs-check.on.fleek.co/
    # https://pl-diagnose.on.fleek.co/#/diagnose/access-content?
    #


    # Check if port 4001 is open on the WAN
    WAN_IP_ADDRESS=$(curl ifconfig.me)
    echo "WAN_IP_ADDRESS = $WAN_IP_ADDRESS"

    # Check if the node is listening on the right port
    ss -tulpn | grep 4001

    # try to connect out to a well-known bootstrap node and then see if it sees us.
    PEER_ID=$(ipfs config --json Identity.PeerID)
    echo "PEER_ID=$PEER_ID"
    ipfs swarm connect /dnsaddr/bootstrap.libp2p.io
    echo "Are we seen?"
    ipfs swarm peers | grep "$PEER_ID"
}

peer_stuff(){
    # http://bafybeiffgolqh2atgstf6kwuch7yyqfikyucio4rhvbmtusrfdeucptmae.ipfs.localhost:8080/how-to/observe-peers/
    # See who you're directly connected to:
    ipfs swarm peers

    PEER_ID=12D3KooWCFcfiBevjQD42aRAELMUZXAGScRiN2NcAthokF4dMnVU
    # Search for a peer
    ipfs routing findpeer $PEER_ID
    # Manually connect to a specific peer
    ipfs swarm connect /p2p/12D3KooWCFcfiBevjQD42aRAELMUZXAGScRiN2NcAthokF4dMnVU
}

cid_info(){
    # Show the number of GB of the file via CumulativeSize
    ipfs files stat /ipfs/bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y

    # Get child nodes
    ipfs refs bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y | wc

    # Number of total nodes in the tree
    ipfs refs --recursive bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y | wc

    # Number of total unique nodes in the tree
    ipfs refs --unique --recursive bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y | wc

    # Get the number of nodes in the CID as wel as other info
    ipfs dag stat bafybeiapgrjibq7ldtuyukiskn7fi6fedjy5cntjq5rouqnlqkb5dq6224
}


test_unique_pin_data(){

    # Create a file unique to the specific node.
    echo "The PeerID of $HOSTNAME is $PEER_ID" > unique_node_file.txt
    ipfs add --progress --pin unique_node_file.txt | tee "unique_node_file.txt.pin.log"
    NEW_CID=$(tail -n 1 unique_node_file.txt.pin.log | cut -d ' ' -f 2)
    echo "NEW_CID=$NEW_CID"
    # Give it a name
    ipfs pin add --name "UniqueFileFor-${HOSTNAME}" --progress "$NEW_CID"
}


remove_all_pins(){
    # References:
    # https://stackoverflow.com/questions/43118022/how-do-i-unpin-and-remove-all-ipfs-content-from-my-machine
    #
    # List named pins
    ipfs pin ls --type="recursive" --names

    # Remove all pins
    ipfs pin ls --type recursive | cut -d' ' -f1 | xargs -n1 ipfs pin rm

    # Garbage collect to cleanup
    ipfs repo gc
}


pin_named_content(){
    ipfs pin add --name shitspotter-2024-07-03 --progress -- bafybeiedwp2zvmdyb2c2axrcl455xfbv2mgdbhgkc3dile4dftiimwth2y
    ipfs pin add --name shitspotter-2021-12-27 --progress -- QmNj2MbeL183GtPoGkFv569vMY8nupUVGEVvvvqhjoAATG
    ipfs pin add --name geowatch-models-2024-01-11 --progress -- bafybeiclo3c4bnhuumj77nxzodth442ybovw77cvbzp7ue23lsfnw4tyxa
    ipfs pin add --name "Crall-Defense-Presentation-2017" --progress QmezNaQ2GypcN8951DxXWEkZdwxtZb8tohWKjHqqGVRDUi
    ipfs pin add --name "Crall-Candidacy-Presentation-2016" --progress QmZDsmeJTwiQKFeCAWA5Vpq1hrK96xkmmLfgkSQ2DDp5qs
    ipfs pin add --name "Crall-Thesis-2017-Final-State" --progress QmTD1nZ4pbrB1SnjkLGt9Cs37mZbabXqjn6YZaAKVEoSvY
    ipfs pin add --name "crall-2023-mcc-fm-relation-paper.pdf" --progress bafkreih66fikzpaic3opzhuyunje7sqapgpyzaxxs3mvbhdpin65x3bbru
    ipfs pin add --name "kwimage-demo-images" --progress bafybeihxu6egfuj2ab3kgpwg67nzd4c44hh5rx5lah4ocdwqhnmx3i6vxu
    # References: https://www.reddit.com/r/ipfs/comments/1fbcft0/just_released_ipfs_redirect_for_reliable_gateway/
    ipfs pin add --name "ipfs-redirect-2024-09-08-v2" --progress QmQonrckXZq37ZHDoRGN4xVBkqedvJRgYyzp2aBC5Ujpyp

    # List named pins
    ipfs pin ls --type="recursive" --names
}


todo_notes_about_jojo_setup(){
    # Add details on how to fix the jojo network issues
    echo "https://chatgpt.com/c/680924fa-4034-8002-a53b-145e2f6e4613"


    #### So jojo has a slow boot time. We can debug this via:
    systemd-analyze
    systemd-analyze blame

    __output__='
    2min 699ms ipfs-healthcheck.service
     2min 23ms systemd-networkd-wait-online.service
       28.371s snapd.seeded.service
       28.283s snapd.service
       27.434s snap.lxd.activate.service
        8.512s hciuart.service
   '

   # delay until after network-online.target:
   sudo systemctl edit ipfs-healthcheck.service
   #
   #
   __manual__='
   Add in

    [Unit]
    After=network-online.target

   '
   #


}

explicitly_provide_pinned_content(){
    mapfile -t CIDS < <(ipfs pin ls --type=recursive --names | awk '{print $1}')
    printf '%s\n' "${CIDS[@]}" | xargs -n1 -P"$(nproc || echo 4)" -I{} sh -c 'echo "Providing {}"; ipfs routing provide "{}"'
}

force_announce_all_pins(){
    __doc__="
    Simple script that forces announcement of all pins.
    "

    # Read all stdout lines into a bash array
    readarray -t LINES < <(ipfs pin ls --type="recursive")

    # Loop over the lines, and accumulate only the CIDS into a new bash array
    CIDS=()
    for line in "${LINES[@]}"; do
        CID=$(echo "$line" | cut -d' ' -f 1)
        CIDS+=("$CID")
    done
    # Print out the CIDS to be announced
    echo "${CIDS[@]}"

    # Announce all CIDS
    ipfs routing provide --verbose "${CIDS[@]}"
}


migrate_ipfs_backends(){
    export OLD_IPFS_PATH=/data/ipfs
    export NEW_IPFS_PATH=/data/ipfs.pebble

    IPFS_PATH="$OLD_IPFS_PATH" ipfs pin ls --type=recursive -q > "$NEW_IPFS_PATH/ipfs-pins.txt"
    wc -l "$NEW_IPFS_PATH/ipfs-pins.txt"

    sudo systemctl stop ipfs  # if you run it as a service

    sudo cp -a "$IPFS_PATH" "${IPFS_PATH}.backup"

}

jojo_backlog_notes(){
    # Might be a good idea?
    ipfs config Datastore.StorageMax 200GB

    ipfs config --json Datastore.BlockKeyCacheSize 262144
    ipfs config --json Datastore.BloomFilterSize 1048576
}
