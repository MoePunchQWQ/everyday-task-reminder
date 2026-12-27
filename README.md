# 桌面任务提醒系统 Readme

## 功能

开机自动提醒今日任务、每晚 23:00 提醒填写明日任务的**本地优先 Windows 桌面工具**，附带循环任务、长期任务排期、定时闹钟、**AI 课表截图识别（DeepSeek V4.1 Flash 单一视觉模型）**与本地规则文段解析。

## 核心能力

- **双提醒形态**：默认 HTML 单页应用（8 个独立页面：提醒 / 任务管理 / 每周循环 / 长期任务 / 定时闹钟 / AI 识别 / 任务日志 / 设置，顶部快捷栏可自定义显示项），可切 WinForms 浮窗；失败自动回退。
- **任务管理**：按日期增删改、完成勾选、全天标记、重要度着色、一键完成/取消、清空归档。
- **每周循环**：按星期提前排好本周剩余任务，自动创建、幂等去重。
- **长期排期**：按各日期的忙碌程度分配到最空闲日期，生成全天任务。
- **AI 课表截图识别**：上传 / 拖拽 / 粘贴课表截图 → 默认由 **DeepSeek API + DeepSeek V4.1 Flash（`deepseek-flash`）** 直接识别并解析为结构化课表 → 周课表网格 + 课程清单展示，自动保存并支持 **JSON / CSV / ICS 日历 / Markdown** 导出、**一键导入所选自然周任务**。模型只输出文字时会用同一模型自动二次解析为 JSON。
- **AI 文段解析**：本地规则提取摘要 / 关键词 / 日期 / 时间并创建任务，关键词可绑定重要度（不联网）。
- **定时闹钟**：倒计时 + 每日定时，HTML 版为独立页面（`#/alarms`），桌面版位于任务管理合并窗口末页。
- **开机自启**：启动项 + 隐藏脚本，无计划任务、无黑框、无需管理员。
- **使用指引**：除设置页外，HTML 各页面右上角均提供「使用指引」，点击查看当前页功能说明。

## 目录结构

```
每日任务提醒/
├─ *.cmd / *.vbs          双击入口（每日任务 / HTML版 / 演示弹窗 / 首次运行）
├─ src/                   PowerShell 脚本与共享库
│   ├─ common.ps1          路径约定、JSON/设置读写、旧数据自动迁移
│   ├─ ai-client.ps1       OpenAI 兼容 Chat/Vision 客户端
│   ├─ schedule-lib.ps1    课表识别：单视觉模型解析 → 规范化/格式化/导出/导入
│   ├─ ai-schedule.ps1     课表识别命令行
│   ├─ desktop-reminder.ps1 / task-manager.ps1 / html-server.ps1
│   ├─ recurring-lib.ps1 / ai-lib.ps1 / demo.ps1 / setup-*.ps1
├─ static/                前端页面
│   ├─ index.html
│   ├─ css/  app.css、纸纹背景 paper-texture.png / paper-texture-dark.png
│   └─ js/  core / tasks / weekly / longterm / alarms / settings / ai / log / guide / app
└─ docs/                  使用说明.txt、产品说明-详细版.md
```

> **个人数据不在项目目录**：运行数据与 API Key 统一保存在 `%USERPROFILE%\taskreminder\`（例如 `C:\Users\<用户>\taskreminder\`），含 `ai-config.json`、`tasks.json`、`settings.json`、`recurring.json`、`task-log.json`、`reminder-state.json` 与 `schedules/`。旧版项目内 `data/` 会在首次运行时自动迁移到该目录并清理，项目文件夹本身可以放心打包分发。

## 三步上手

1. 开机后等待提醒（默认浏览器页面；浏览器不可用自动弹窗）。
2. 双击 `每日任务.cmd` 填任务，或 `HTML版任务提醒.cmd` 用网页版。
3. 双击 `演示弹窗.cmd` 可无副作用体验早晚提醒；网页版除设置页外，各页面右上角都有「使用指引」，点击查看当前页说明。

## AI 课表截图识别怎么用

1. 打开 HTML 版 → 顶部「AI 识别」→「识别模型配置」；默认使用 **DeepSeek API + DeepSeek V4.1 Flash（`deepseek-flash`）**，填写 API Key 即可直接识别：

   | 用途 | 服务 | Base URL | 模型 |
   |---|---|---|---|
   | 截图 → 课表 JSON（同时完成 OCR 与解析） | DeepSeek API | `https://api.deepseek.com` | `deepseek-flash`（DeepSeek V4.1 Flash） |

   也支持其他 OpenAI 兼容的视觉模型（如 `qwen-vl-plus` / `glm-4v-plus`）或本地部署的视觉服务（如 `http://127.0.0.1:8085/v1`，可**留空 API Key**）；DeepSeek API Key 也可用环境变量 `DEEPSEEK_API_KEY` 提供。「测试连接」会按**当前表单内容**用生成的小图实测（不落盘），确认通过后记得点「保存配置」；配置保存在 `%USERPROFILE%\taskreminder\ai-config.json`，接口不回传明文 Key。
   旧版 `ocr + llm` 双模型配置会自动迁移：读取旧 `ocr` 段（具备视觉能力）作为唯一的识别模型，保存后写为新格式。
2. 在「课表截图识别」上传 / 拖拽 / Ctrl+V 粘贴截图，自动完成识别与结构化解析；若模型只输出纯文字，会由同一模型再解析一次为 JSON。
3. 查看课表网格与清单，下载 JSON / CSV / ICS / Markdown，或选择某一周点「导入该周任务」（按周次过滤，重复导入自动跳过）。

命令行同样可用：

```powershell
powershell -ExecutionPolicy Bypass -File src\ai-schedule.ps1 -Image 课表.png -ImportWeek 2026-12-21
powershell -ExecutionPolicy Bypass -File src\ai-schedule.ps1 -CheckConfig
```

> 未配置识别模型时程序完全本地运行，不会联网；只有主动识别课表时，压缩后的图片才会发送到你配置的 API。

## 默认参数

| 项 | 值 |
|---|---|
| 提醒形式 | HTML |
| 忙碌度权重 | 0.2 |
| 重要度 | 一般 |
| 轮询间隔 | 15 秒 |
| 本地服务 | `127.0.0.1:8765`（仅本机） |

## 重要度系数

紧急重要 `1` / 紧急不重要 `0.75` / 不紧急重要 `0.75` / 一般 `0.5` / 不紧急不重要 `0.25`。

## 常用入口

| 需求 | 操作 |
|---|---|
| 判断自启是否正常 | `src\setup-autostart.ps1 -Check` |
| 立即看今日任务 | 桌面「早间提醒」快捷方式 |
| 配置闹钟/循环/长期任务 | HTML 顶部快捷栏对应独立页（`#/weekly` / `#/longterm` / `#/alarms`）；桌面版为任务管理合并窗口对应标签页 |
| 暂停提醒 | 在 `%USERPROFILE%\taskreminder\` 新建空文件 `stop.flag` |
| 弹窗版回归检查 | `src\button-check常驻检查脚本.ps1` |

## 特点

本地存储、默认不联网、零第三方依赖；桌面与 HTML 共用同一份用户目录数据（`%USERPROFILE%\taskreminder\`）；保存按钮统一蓝底白字；任务文字按 5 档重要度着色：同一色系内由浓到淡区分重要程度，设置页可选色系（朱砂/琥珀/松绿/黛蓝/藕紫/青瓷或自定义基色）或关闭，文字标签始终保留；旧版项目目录数据首次运行自动迁移到用户目录。

详细功能、架构、接口、排障见 `每日任务提醒/docs/产品说明-详细版.md`；日常维护见 `每日任务提醒/docs/使用说明.txt`。
