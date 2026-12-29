# Annual Summary Studio · 年度影像与时光手账剪辑台

一个**零外部依赖、纯本地运行**的 macOS 年度总结工具。结合本地照片时间轴、超长文 SQLite 持久化手账、无损修图（裁剪 / 旋转 / 打码）、高清杂志风长图排版，以及基于 **真实 BGM 鼓点卡点** 的 1080p 剧场风年度总结视频一键剪辑。

---

## 核心特性

- **零外部依赖（Zero External Dependencies）**
  - 无需安装 `ffmpeg`、`pip` 依赖或 `Node.js`；
  - 后端使用 Python 3 标准库 + SQLite（WAL 模式）；
  - 缩略图生成、音频 BPM 节拍分析、Apple 反向地理编码与 1080p H.264 硬件加速渲染全部由 4 个轻量级原生 Swift CLI 驱动（`ImageIO` / `CoreLocation` / `AVAssetWriter` / `CoreGraphics` / `CoreText`）。
- **年度照片时间轴管理**
  - 按精确拍摄时间自动聚合每一天的照片，支持月份快跳、城市/场景搜索、正序/倒序切换；
  - 支持**鼠标按住滑动连选 / `Shift` 区间连选**高速批量删除（安全移入本地回收站，按日期分页浮窗随时单张/批量放回）；
  - 支持**拖拽照片调整顺序**、**自定义添加日期**、**本地上传 / 拖拽 / `⌘+V` 剪贴板直接粘贴照片**。
- **无损修图（绝不改动原照片）**
  - 内置 **✂️ 裁剪**（自由 / 1:1 / 4:3 / 3:4 / 16:9 / 9:16）、**↻ 90° 旋转** 与 **🟦 打码**（画笔涂抹 / 框选区域，马赛克 / 模糊可调）；
  - 编辑结果保存在项目独立目录 `data/edited_photos/` 下，原照片 100% 保持原封不动，页面内原地无缝替换展示。
- **超长文手账与精准地点**
  - 摆脱浏览器 `localStorage` 限制：按天增量写入本地 SQLite（WAL）并自动镜像 JSON，支持失焦/刷新 `sendBeacon` 防丢保护与一键导出 Markdown 文稿；
  - 支持 **Markdown 链接**（`[标题](URL)` 快捷插入与实时可点击跳转）；
  - 自动解析 macOS 苹果照片库反向地理编码（`ZREVERSELOCATIONDATA`）与 `CoreLocation`，按日提取精确到商圈/景点/街道的**具体地点**并支持单日多选。
- **一键导出年度总结长图 & 真实卡点 MP4 视频**
  - **高清长图（PNG）**：内置暖纸杂志风 / 暗夜胶片风 / 极简白卡风 3 套排版，浏览器高清 Canvas 实时渲染下载；
  - **剧场风卡点视频（1080p MP4）**：内置原生音频节拍分析器（自动检测 BPM、鼓点瞬态与能量曲线），将全年所有保留照片自动编排为 1–6 图剧场拼贴，**每个切镜精准踩在真实鼓点上**，搭配暗夜天鹅绒舞台光束、古铜金双边框、四角纹饰、飘动星尘与宋体排期单，支持 16:9 横屏与 9:16 竖屏。

---

## 环境要求

- **macOS**（推荐 Apple Silicon，启用 VideoToolbox 硬件加速）
- **Python 3.9+**（系统自带或任意 Python 3）
- **Xcode Command Line Tools**（用于首次自动编译 `tools/*.swift`，如未安装运行 `xcode-select --install`）

---

## 快速开始

### 1. 克隆项目并创建个人配置

```bash
git clone git@github.com:messywind/Annual-Summary.git
cd Annual-Summary
cp config.example.json config.json
```

编辑 `config.json`（该文件已被 `.gitignore` 忽略，不会上传到 Git）：

```json
{
  "year": 2026,
  "photos_dir": "~/Pictures/2026",
  "photos_library_db": "~/Pictures/Photos Library.photoslibrary/database/Photos.sqlite",
  "bgm_dirs": ["~/Music"],
  "default_bgm": "",
  "avatar_path": "",
  "author": "YourName",
  "title": "我的 2026 年度总结",
  "subtitle": "光影为序，记录这一年的每一次出发与相遇",
  "footer": "2026 · 感谢这一年的每一刻",
  "port": 8765
}
```

### 2. 一键编译并启动

```bash
chmod +x start.sh
./start.sh
```

也可以直接通过命令行参数临时指定照片目录和年份：

```bash
./start.sh --photos ~/Pictures/2026 --year 2026 --reindex
```

启动后在浏览器访问：**http://127.0.0.1:8765**

---

## 项目结构

```text
Annual-Summary/
├── start.sh                 # 一键编译 Swift 工具、建立索引并启动服务
├── config.py                # 统一配置加载器（config.json + 环境变量覆盖）
├── config.example.json      # 示例配置文件
├── server.py                # 本地 Web 服务 + SQLite WAL 持久化 + 全部 REST API
├── index_photos.py          # 年度照片时间轴索引器
├── enrich_locations.py      # Apple Photos 反向地理编码 & CoreLocation 地点解析
├── beat_planner.py          # BGM 鼓点卡点分镜规划器（全量照片 1-6 图智能拼贴）
├── tools/
│   ├── thumb_gen.swift      # 原生 ImageIO 缩略图生成器（支持 HEIC/DNG/RAW/JPG/PNG）
│   ├── beat_analyzer.swift  # 原生 AVAudioFile PCM 节拍与能量曲线分析器
│   ├── geo_lookup.swift     # 原生 CoreLocation 中文具体地点反向解析
│   └── video_maker.swift    # 原生 AVAssetWriter + CoreGraphics 1080p 剧场卡点剪辑引擎
└── web/
    ├── index.html           # 时间轴主界面与长图/视频/修图/回收站浮窗
    ├── style.css            # 暖纸手账 UI 样式
    └── app.js               # 交互逻辑、自动保存、Canvas 高清长图、打码与裁剪器
```

---

## 隐私与安全设计

- **100% 本地离线优先**：照片原件、日记数据库、缩略图缓存、音频与导出视频全部保存在本地，不上传任何第三方服务器；
- **默认严格忽略隐私文件**：`.gitignore` 已屏蔽 `config.json`、`data/`、`cache/`、`exports/` 及编译产物；
- **原照片零破坏**：删除操作默认移入可随时恢复的回收站目录；裁剪、旋转、打码均以覆盖副本方式存储，原照片始终保持只读无损。

---

## License

[MIT License](./LICENSE)
