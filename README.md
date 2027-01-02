<p align="center"><img src="docs/icon.png" alt="YaoVox" width="104"></p>
<h1 align="center">YaoVox · 遥声</h1>
<p align="center">用蓝牙遥控器听写、操作电脑，把指令交给正在使用的 Agent。</p>
<p align="center">Push-to-talk dictation, desktop navigation and native Mac tools for AI agents.</p>

<p align="center">
  <a href="https://github.com/0xmatrix-io/YaoVox/releases/latest">下载安装包</a> ·
  <a href="https://0xmatrix-io.github.io/YaoVox/">项目官网</a> ·
  <a href="docs/guide.md">使用指南</a> ·
  <a href="docs/commands.md">语音操作</a> ·
  <a href="docs/mcp.md">MCP 接入</a> ·
  <a href="docs/build.md">从源码构建</a>
</p>

**按住话筒说话，松开就把文字写到光标所在的位置。** 想操作 Mac，先按一下电源键再说。用 Codex、Claude 或其他 Agent 时，在当前会话里说出任务，检查草稿后按中键提交。

<p align="center"><img src="docs/keymap.png" width="850" alt="遥声的键位方案，可分别设置单击、双击、长按和应用专属动作"></p>

## 看看实际操作

[播放 41 秒操作对比](https://0xmatrix-io.github.io/YaoVox/#demo) · [查看测试条件与数据](docs/benchmark.md) · [五行键盘截图](docs/media/shortcut.png)

<p align="center"><img src="docs/media/voice.gif" width="760" alt="顶部胶囊显示测试文字。周五改成周六，划掉旧词和改口指令，最终只保留修改后的草稿。"></p>

浮窗录制使用测试转写文本，展示实时字幕、删除线和最终稿。实际识别结果取决于所用语音服务。

## 从一句话开始

| 你想做什么 | 在 Mac 上怎么用 |
| --- | --- |
| 写一段话 | 把光标放进输入框，按住话筒说「周五下午三点开会」。松手写入，发送由你确认。 |
| 说到一半改词 | 开启豆包智能整理，在同一段里说「这一段讲的是选词改动。你把我前面这个选词改动改成选词改写。」松手后写入「这一段讲的是选词改写。」 |
| 修改已写入的草稿 | 光标留在原输入框，再按住话筒说「把输入框里的周五改成周六」。遇到重名，选中其中一处说「改成周六」。[改词说明](docs/guide.md#修改已经写进输入框的词) |
| 切换窗口、选择项目 | 左右切窗口，上下选列表或问答选项，中键确认。也可以给某个应用单独改键。 |
| 打开设置页 | 按一下电源，再按住话筒说「打开系统设置，找到蓝牙页面」。遥声在本机定位页面，保留蓝牙开关原状态。 |
| 边说边操作 | 用豆包流式转写，按电源后一直按住话筒说「打开系统设置，去蓝牙」，稍停，再说「再去外观」。目标明确时，松手前就能看到页面切换。 |
| 把多步任务交给 Agent | 在当前会话的输入框里口述任务，按中键提交。接入 MCP 后，Agent 可以调用遥声来选择侧栏、切换标签、聚焦搜索框。 |

## 安装和配对

[下载 Mac 版和 Windows 预览版](https://github.com/0xmatrix-io/YaoVox/releases/latest)。选择对应平台的文件，可用同名 `.sha256` 校验。公开包使用临时签名，系统可能提示未知发布者。

| 平台 | 安装包 | 功能范围 |
| --- | --- | --- |
| Mac · Apple 芯片，macOS 26+ | `arm64.dmg` | 听写、按键方案、窗口切换、连续语音操作和 YaoVox Native MCP。 |
| Windows 10 2004+ · x64 预览版 | `win-x64.zip` | 解压后运行 `YaoVox.exe`，支持听写、按键方案和确认发送。[Windows 设置](docs/guide.md#windows-x64-预览版) |

> 从 0.12.0 起，Mac 安装包包含连续语音操作和 YaoVox Native。MCP 默认关闭，按需在「电脑操作」中启用。Windows 预览版暂不支持这两项功能。

### 在 Mac 上开始听写

1. 在系统蓝牙设置配对遥控器，打开遥声选择设备。在「按键测试」里按实体键，未识别的按键可手动匹配。
2. 按需允许蓝牙、输入监控和辅助功能。在「语音设置」里一键下载并选用 **SenseVoice Small**，可离线听写，无需 API Key。
3. 切到「语音控制」，在空白文档里试说一句。打开[键位方案](docs/guide.md#键位方案)可以按应用设置单击、双击和长按，用屏幕键盘选 `⌘ + 回车`，也能把打开应用、等待窗口和聚焦输入框串起来。

小米 **RC001-MS** 在 Mac 上可直接使用遥控器话筒。其他蓝牙 HID 遥控器可尝试匹配按键，收音能力需要单独验证。通用模式可触发系统当前音频输入。[设备兼容性与配对](docs/guide.md#第一次连接)

## 在 Mac 上操作电脑

「语音设置」决定谁来转写，「电脑操作」决定谁来执行。这两项可以分开选。

- **听写** 可用本机模型，或配置豆包流式 2.5。豆包智能整理会标出删掉的口头语和改动的字词，最终稿写入输入框。电脑口令使用原始转写。
- **本机操作** 默认用 macOS 辅助功能查找应用、侧栏、列表和按钮。遥声核对目标后逐步执行，白色指针和步骤编号标出操作位置。按返回可停止后续步骤。
- **模型直接操作** 可接入支持工具调用的 OpenAI 兼容接口或本地网关。目前可直接打开 [Gmail 和 Google Search Console](docs/commands.md#用浏览器打开指定站点)，例如「打开谷歌浏览器，打开 Gmail」。同一次长按内，模型能接着已完成的步骤继续，口令不会逐句发到聊天窗口。也可选「本机优先 · 模型」，只在本机无法解析口令时询问模型。
- **Codex Computer Use** 可按需开启，用来处理需要理解画面或跨应用规划的任务。也可让当前 Agent 自己选择工具。

[执行方式与口令示例](docs/commands.md) · [模型设置和用量](docs/commands.md#配置口令模型) · [应用访问权限](docs/commands.md#应用访问)

## 和 Agent 配合

### 给 Agent 说话

在「语音控制 → 电脑操作」开启「自动定位当前会话」。遥声会尝试定位受支持的对话框。使用 Codex、Claude 或其他 Agent 时，如果没有自动聚焦，先点击当前会话的输入框再听写。只用听写和确认发送，无需配置 MCP。

### 让 Agent 操作 Mac

在「语音控制 → 电脑操作」中开启「遥声原生控制 · MCP」，复制配置到支持 stdio 的客户端。Agent 自行决定何时调用 **YaoVox Native**，也可以继续用自带的 Computer Use。

| 工具 | 作用 |
| --- | --- |
| `yaovox_status` | 检查遥声是否就绪，获取已授权的前台应用标识 |
| `yaovox_inspect` | 查看可用控件数量和搜索框焦点状态 |
| `yaovox_navigate` | 一次在一个应用内执行最多 10 步导航，返回已核实的步数和耗时 |

MCP 默认关闭。它不返回屏幕截图、聊天正文或输入框内容，也不提供发送消息或执行脚本的工具。[接入 Codex、Claude 和其他兼容客户端](docs/mcp.md)

## 数据与用量

- 想全程留在本机，可选本机语音识别和「仅本机」。选择豆包后，本次遥控器音频会交给火山引擎。剩余时长由本机估算，请以服务商账单为准。
- 口令模型可收到口令文字、应用名及本次操作进度。工具栏信息需另行开启。本地网关是否转发请求取决于你的配置。选择 Codex 时，授权范围内的窗口内容或截图可能交给 Codex。
- 语音时长、口令模型 token 和 Agent 用量分开计算。长文本可能临时使用剪贴板，避免口述密码或验证码。[语音与数据说明](docs/guide.md#语音与数据)

## 参与开发

在装有 Xcode 26 的 Apple 芯片 Mac 上，运行 `./build.sh` 生成 `dist/YaoVox.app`，运行 `./scripts/test.sh` 执行默认测试。[构建与测试说明](docs/build.md)

欢迎在 [Issues](https://github.com/0xmatrix-io/YaoVox/issues) 分享遥控器型号、系统版本、按键测试结果和话筒兼容情况。请隐去设备序列号、密钥和私人内容。

## 许可与致谢

YaoVox 源码采用 [GPL-3.0-only](LICENSE)。第三方模型和运行库分别适用各自的许可。

- 感谢 gklab 和 [MacWork](https://github.com/gklab/MacWork/tree/3e381e7a7fd7a8916f7428e0697129f7f579588d) 的贡献者开放 macOS 辅助功能工具。遥声复用了窗口读取、控件操作和点击实现，并自行处理口令解析、焦点校验和遥控器交互。[集成说明](Extras/MacWork/ACKNOWLEDGEMENTS.txt) · [Apache 2.0](Extras/MacWork/LICENSE.txt)
- 可选的 [DiveSky](https://github.com/pvasylets/DiveSky/tree/b47f58d1803210494dab5cf9ad069bfbcd09bb76) 提供连续导航和本机看屏组件 · [MIT](Extras/DiveSky/LICENSE.txt)
- SenseVoiceSmall by FunAudioLLM / FunASR, Alibaba Group · [原始模型](https://huggingface.co/FunAudioLLM/SenseVoiceSmall) · [模型许可](Extras/SenseVoice/SenseVoice-License.txt) · [INT8 转换来源](Extras/SenseVoice/SenseVoiceSmall-Model.txt)
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) · [Apache 2.0](Extras/SenseVoice/sherpa-onnx-LICENSE.txt)
- [ONNX Runtime](https://github.com/microsoft/onnxruntime) · [MIT](Extras/SenseVoice/ONNX-Runtime-MIT.txt) · [第三方声明](Extras/SenseVoice/ONNX-Notices.txt)
