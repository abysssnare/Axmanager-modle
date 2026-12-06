#!/system/bin/sh
# 测试桩：逐行打印收到的参数，用来验证 WebUI 传参没有被外层 shell 改写
while [ $# -gt 0 ]; do
    printf '[%s]\n' "$1"
    shift
done