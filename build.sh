#!/bin/bash
# FeiQX v2.0 构建脚本:swiftc 直编 + 手工组 bundle(无需 Xcode)
set -e
cd "$(dirname "$0")"

APP=build/FeiQXV2.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "== 编译 =="
swiftc -O -o "$APP/Contents/MacOS/FeiQXV2" $(find Sources -name "*.swift") \
    -framework AppKit 2>&1

cp Info.plist "$APP/Contents/Info.plist"
# LOGO:🕊 emoji 图标
cp Resources/dove-emoji.icns "$APP/Contents/Resources/DoveIcon.icns"
# 欢迎动画:和平鸽 GIF(284-和平鸽🕊️.gif 原样)
cp Resources/dove-splash.gif "$APP/Contents/Resources/dove-splash.gif"
# 表情:96 个 GIF(FeiqEmoji 按 Resources/face/N.gif 加载)
mkdir -p "$APP/Contents/Resources/face"
cp Resources/face/*.gif "$APP/Contents/Resources/face/"
# 开场横幅:FeiQX LOGO 图(启动页从分割线向右划出)
cp Resources/feiqiu.png "$APP/Contents/Resources/feiqiu.png"
# V2 关于页/启动页素材:头像/微信码/收款码×2/联系图标×4(两模板共用同一批,经 Bundle 读取)
for f in avatar256.png wechat-qr.jpg support-wechat.png support-alipay.png github.png wechat.png bilibili.ico xhs.ico; do
    cp "Resources/$f" "$APP/Contents/Resources/"
done

codesign --force -s - "$APP" >/dev/null 2>&1 || true

echo "== 完成 =="
ls -la "$APP/Contents/MacOS/FeiQXV2"
echo "运行: open $APP"
