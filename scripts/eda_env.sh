# eda_env.sh —— 被 scripts/*.sh source。
# 标准 grading 镜像（Dockerfile.api）里 iverilog/yosys 已在 /usr/bin，
# 此时本脚本什么都不做。若当前快照未系统安装 EDA 工具，而存在用户态
# 本地解包前缀（如 /home/node/eda/root），则把它加到 PATH 与库路径，
# 让同一套脚本在本机快照里也能直接跑通。
if ! command -v iverilog >/dev/null 2>&1 || ! command -v yosys >/dev/null 2>&1; then
    for _eda_prefix in "$HOME/eda/root" "/home/node/eda/root" "/root/eda/root"; do
        if [ -x "$_eda_prefix/usr/bin/iverilog" ] && [ -x "$_eda_prefix/usr/bin/yosys" ]; then
            export PATH="$_eda_prefix/usr/bin:$PATH"
            if [ -d "$_eda_prefix/usr/lib/x86_64-linux-gnu" ]; then
                export LD_LIBRARY_PATH="$_eda_prefix/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
            fi
            break
        fi
    done
fi
unset _eda_prefix
