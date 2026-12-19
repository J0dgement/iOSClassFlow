# 轻课 ClassFlow (iOS 原生课表应用)

纯 SwiftUI 编写、零第三方依赖的原生 iOS 课表应用，采用 iOS 26 液态玻璃风格，支持直接导入教务系统导出的 `.xls` / `.xlsx` / `.csv` 课表文件，并可通过 GitHub Actions 自动云端打包 `.ipa` 使用 Sideloadly 安装到 iPhone。

## 核心功能

- **多格式 `.xls` 课表原生解析（纯 Swift，无外部依赖）**
  - 原生二进制 Excel 97–2003（OLE2 / CFBF + BIFF8 `.xls`，含共享字符串 SST 跨段与合并单元格 `MERGECELLS`）
  - 国内高校教务系统常见的 HTML 表格伪装 `.xls`（自动识别 UTF-8 / GB18030，解析 `rowspan` / `colspan`）
  - Excel SpreadsheetML XML `.xls`
  - 现代 `.xlsx`（纯 Swift ZIP + XML 解析）与 `.csv` / `.tsv`
- **智能双模式课表识别**
  - 自动区分「二维网格课表（正方/强智/树维/URP 等）」与「逐行列表课表」
  - 自动拆分同格多门课，识别课程名、教师、教室、节次与单双周/复合周次（如 `1-8,10-16周`、`1-15周(单)`）
  - 导入前提供勾选预览，支持「合并导入」或「替换当前课表」
- **优雅的 iOS 原生体验**
  - 周课表网格：支持左右滑动切周、周次快选、回本周、隐藏周末、灰显非本周课程、点击空白快速加课
  - 今日课表：按时间轴展示当天课程与上课时间
  - 支持从微信 / QQ / iOS「文件」通过「用其他应用打开」直接导入 `.xls`
  - 内置标准高校作息预设、自定义每节课时间与「加载示例课表」

## 云端编译与安装（无需 Mac）

1. 将本目录推送到你的 GitHub 仓库（`main` 分支）。
2. GitHub Actions（`.github/workflows/build-ipa.yml`）会自动在 `macos-26-intel` 上运行 `xcodegen` 并构建无签名 `ClassFlow.ipa`，同时上传到 Actions Artifacts 与 Releases（`latest`）。
3. 下载 `ClassFlow.ipa`，拖入 **Sideloadly** 安装到 iPhone 即可。
