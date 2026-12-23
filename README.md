# LiveSubtitles

轻量级原生 macOS 实时双语悬浮字幕工具，适用于现场讲座、学术报告和外语课程。

基于 Apple 原生 `AppKit` + `AVFoundation` + `Speech` 框架构建，零第三方依赖，编译只需 2 秒。

## 核心特性

- **全局置顶悬浮窗**：半透明圆角字幕条，支持全屏 PPT / 视频上方悬浮、自由拖动与缩放、随时调节字号（`A- / A+`）。
- **实时收音与双语对照**：自动通过 macOS 麦克风收音并实时转写（含实时音量指示条），同时展示上一句与当前句的双语字幕。
- **大模型上下文翻译**：支持接入任意 OpenAI 兼容接口（内置 **DeepSeek、OpenAI、Gemini、通义千问、OpenRouter、本地 Ollama** 预设），自动携带最近 3 句上下文与自定义「讲座术语」纠正语音识别同音错词；API 异常时自动回退至免费 Google 翻译，保证字幕不中断。
- **多语种切换**：内置 `英语 → 中文`、`中文 → 英语`、`日语 → 中文`、`韩语 → 中文`、`法语 → 中文`、`德语 → 中文`。
- **自动保存双语笔记**：每场讲座自动以带时间戳的 Markdown 格式保存到 `~/Documents/LiveSubtitles/transcripts/`，点击顶部「记录」即可打开。

## 系统要求

- macOS 13.0+
- Xcode Command Line Tools（`swiftc`）

## 快速开始

```bash
git clone https://github.com/San-Y108/live-subtitles.git
cd live-subtitles
chmod +x build.sh
./build.sh
open LiveSubtitles.app
```

首次运行请在系统弹窗中允许 **麦克风** 和 **语音识别** 权限。

## 配置大模型翻译

1. 点击字幕条右上角 **「大模型」** 按钮。
2. 选择模型预设（如 DeepSeek / OpenAI / Gemini / 通义千问 / 本地 Ollama）并填入 API Key。
3. 可选填写 **「讲座术语」**（如 `AI, NVIDIA, GPU, SaaS, VC`），帮助大模型结合上下文自动修正语音识别误差。
4. 点击 **「测试连接」** 验证后保存即可（配置保存在本机 `UserDefaults`，不会写入代码仓库）。

## License

MIT
