# YaoVox Native · 遥声原生控制

[返回首页](../README.md) · [使用指南](guide.md) · [电脑操作](commands.md) · [构建与测试](build.md)

想把话交给当前会话处理，只需开启[自动定位当前会话](guide.md#当前-agent-会话)。如果希望 Agent 也能在 Mac 上选择侧栏、切换标签或聚焦输入框，可把遥声配置为本地 MCP 服务。

## 开启与授权

1. 使用含本机导航组件的 macOS 构建，为遥声授予系统辅助功能权限。打开「语音控制 → 电脑操作」，初次试用建议将执行方式设为「仅本机」。
2. 在「应用访问」中选择「自定义」并允许目标应用，或使用「始终允许」。「每次询问」下 MCP 无法执行导航。请只接入信任的客户端。
3. 打开「遥声原生控制 · MCP」，点「复制配置」。保持遥声运行，客户端使用本机可执行文件加 `--mcp` 参数通过 stdio 连接。

「模型直接操作」「模型优先」「本机优先 · 模型」也支持 MCP 导航。切到「自动 · 可用 Codex」或两个 Codex 模式时，MCP 导航不可用。Agent 可自行选择遥声或自带的 Computer Use。遥声在本地核对目标，处理 MCP 请求时不再调用口令模型。

## 接入客户端

- Codex 可用 `codex mcp add yaovox -- "/Applications/YaoVox.app/Contents/MacOS/YaoVox" --mcp` 注册。请按实际位置替换路径。
- Telior Agent 在「扩展 → MCP 服务 → 添加 MCP」选择本地命令，填写名称 `yaovox`，启动命令填上面可执行文件的完整路径和 `--mcp` 参数。保存并探测工具。
- 其他支持 stdio 的客户端可从复制的配置中读取 `command` 和 `args`。移动应用后请更新路径。升级后如仍运行上一版本的 stdio 进程，请在客户端重新连接该服务。

若遥声安装在「应用程序」目录，使用 `mcpServers` 格式的客户端可以参考下面的配置。其他安装位置以遥声复制出的路径为准。

```json
{
  "mcpServers": {
    "yaovox": {
      "command": "/Applications/YaoVox.app/Contents/MacOS/YaoVox",
      "args": ["--mcp"]
    }
  }
}
```

## 工具

首次连接可先调用 `yaovox_status` 检查状态。知道目标时可以直接调用 `yaovox_navigate`。

- `yaovox_status` 返回本机状态和获准的前台应用标识。
- `yaovox_inspect` 只读指定的前台应用。传入 `bundle`，返回可用侧栏行、列表行、标签、搜索框数量及搜索框焦点状态。控件未暴露给辅助功能时计数可能为零。
- `yaovox_navigate` 一次最多 10 步。可选侧栏、标签、列表，聚焦搜索框或点击导航按钮。最后一步可用 `{"op":"focus","value":""}` 定位对话框，保留已有草稿。结果包含核实的步数和本机耗时，不重复执行已完成或结果不明的动作。

指定目标应用的 bundle ID，默认只操作前台，只有明确要求切换应用时才传 `activate: true`。例如打开系统设置的蓝牙页面

```json
{"bundle":"com.apple.systempreferences","activate":true,"steps":[{"op":"sidebar","value":"蓝牙"}]}
```

下面是测试窗口的示例。实际使用时换成目标应用的标识和界面上的控件名。三步会依次切到视频标签、展开侧边栏、聚焦搜索框。

```json
{"bundle":"org.yaovox.NativeLab","steps":[{"op":"tab","value":"视频"},{"op":"button","value":"显示侧边栏"},{"op":"search","value":""}]}
```

## 访问范围

服务默认关闭。开启后同一 Mac 账户下能启动这份遥声程序的本地客户端都能请求导航，范围取决于本机执行方式和「应用访问」设置。建议按需授权。连接只在本机，工具不返回截图、姓名列表、聊天正文或输入框内容，也不提供模拟发送、任意快捷键或脚本执行。操作中按遥控器返回键可停止后续步骤。遇到结果不明请先核对窗口，避免重复操作。
