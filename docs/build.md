# 从源码构建遥声

[返回首页](../README.md) · [使用指南](guide.md) · [电脑操作](commands.md) · [Agent 接入](mcp.md)

## macOS

适用 Apple 芯片、macOS 26 及以上。使用带 macOS 26 SDK 的 Xcode 26 工具链，先确认已安装 Git、Swift、Clang 和 iconutil。命令行会话另需 tmux。

```sh
git clone https://github.com/0xmatrix-io/YaoVox.git
cd YaoVox
./build.sh
open dist/YaoVox.app
```

构建脚本从固定版本下载 sherpa-onnx 和 ONNX Runtime，按 SHA-256 校验。默认使用本机临时签名。更新后如权限失效，在系统设置中重新授权当前应用。用自己的签名身份构建时可指定环境变量 `LOCAL_SIGN_ID`。

默认构建不含模型权重。在首页打开 **语音设置**，选择 **SenseVoice Small → 一键下载**。也可在构建时运行 `YAO_BUNDLE_MODEL=1 ./build.sh` 将约 240 MB 的模型与词表放入应用。

标准 Mac 构建会编译本机导航组件，并在应用内附上第三方许可和致谢。用 `YAO_MACWORK=0 ./build.sh` 可跳过。要同时运行独立的 AppKit 测试窗，请使用以下命令。

```sh
mkdir -p .build/macwork-stage
./scripts/build-macwork.sh "$PWD/.build/macwork-stage"
YAO_TEST_NATIVE_NAVIGATION=1 YAO_MACWORK_STAGE="$PWD/.build/macwork-stage" ./scripts/test.sh
```

## 可选的视觉组件

可选构建 [DiveSky](https://github.com/pvasylets/DiveSky/tree/b47f58d1803210494dab5cf9ad069bfbcd09bb76) 连续导航和本机看屏。使用 Swift 6.2 或更新版本和 Python 3。构建脚本从固定版本编译命令解析、语言资源、窗口读取、控件检查和规划组件，随应用附上 MIT 许可。联编不会自动下载模型。

```sh
mkdir -p .build/dive-stage
./scripts/build-divesky.sh "$PWD/.build/dive-stage"
YAO_DIVE_STAGE="$PWD/.build/dive-stage" ./scripts/test.sh
YAO_DIVE_STAGE="$PWD/.build/dive-stage" ./build.sh
```

## Windows x64

在 Windows 上安装 .NET 10 SDK 和 PowerShell 7，在仓库根目录执行

```powershell
pwsh -File Windows/package.ps1
```

脚本会生成便携 ZIP 和校验文件，并对解压后的程序执行自检。可选 `-AdHoc` 使用一次性自签名。详见 [Windows 使用说明](../Windows/使用说明.txt)。

## 测试与贡献

运行 `./scripts/test.sh` 检查按键映射、设备隔离、语音分段、发送判断、模型偏好与额度保护。已安装 tmux 时也会测试两个独立命令行会话。硬件兼容性请用真实设备复核。提交兼容性反馈时可附型号、系统版本、按键测试结果及是否提供系统音频输入，不要附密钥、设备序列号、私人录音或聊天内容。

测试脚本默认不联网调用模型。如需测试模型接口，保留上面的 `YAO_MACWORK_STAGE` 设置，另设 `YAO_TEST_MODEL=1`、`YAO_MODEL_URL`、`YAO_MODEL_ID` 和 `YAO_MODEL_API`（`chat` 或 `responses`）。此测试会把四句模拟口令交给所选服务，核对返回计划，不操作你的应用。模型服务可能计费。
