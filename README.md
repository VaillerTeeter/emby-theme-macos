# emby-theme-macos

给 [Emby Server](https://emby.media/) 的 Web 界面加主题：在 **nginx 反向代理层**注入，Emby 本体一行代码都不改。使用 Bash + nginx `sub_filter` + 原生 HTML/CSS/JS 构建，无构建步骤、无运行时依赖。

## 已实现功能

- **首页轮播 `home`** — 首页顶部整屏轮播：高清背景、片名 / 年份 / 类型 / 评分 / 时长、简介、媒体库标签、圆点与左右切换；一个库播完自动接下一个库，最后一个库播完回到第一个。只取 `Movie` / `Series`，自动排除季文件夹、未识别的散装文件、`第 N 季` / `Specials` 这类脏条目，并跳过「合集」「播放列表」视图
- **加载页 `loading`** — 打开页面时的全屏加载动效；等 Emby 真正渲染出内容才消失（不依赖固定超时），也可以点击跳过
- **探针 `probe`** — 只在控制台打一行日志、给 `<html>` 加个标记，用来确认注入链路真的通了
- **缓存安全的资源发布** — 每次安装对所有资源算一个 `build_id`，发布到 `/theme/<build_id>/…`；资源一变路径就变，浏览器缓存不会串版本
- **失败即回滚** — 改配置前先备份，改完先 `nginx -t`，通过才 reload；不通过就还原备份并删掉新 snippet
- **零侵入卸载** — 只删除自己创建的东西：`# >>> ves-theme >>>` include 块、`snippet.conf`、`theme/<build_id>/`，站点配置恢复为安装前内容

## 工作原理

入口页 `<html>` 在返回浏览器的途中被 nginx 改写，样式与脚本从服务器本地磁盘直出：

```text
浏览器 ──HTTPS──> nginx（域名 / 证书 / 一行 include） ──> Emby :8096
                        │
                        ├─ /web/index.html    改写后返回（sub_filter 注入标签）
                        └─ /theme/<build_id>/ 直接从本地磁盘读取
```

- 只往站点配置里加一个被 `# >>> ves-theme >>>` 包裹的 `include` 块，Emby 的二进制、数据库、插件、媒体库全都不被触碰
- 注入的脚本全部带 `defer`，且模块自己会检测是否在对应页面，不在就完全不动
- 原生客户端（iOS / Android / TV）不加载 Web UI，因此不受影响

## 开发工作流

### 初次克隆后

```bash
git clone https://github.com/VaillerTeeter/emby-theme-macos.git
cd emby-theme-macos
```

运行环境需要：

- nginx —— 本机安装（systemd 或直接进程）或 Docker 容器都支持
- 入口页（`/web/index.html`）必须经过这台 nginx，否则无从改写
- bash 3.2+（macOS 自带版本即可）、`curl`、`awk`、`sed`、`grep`
- `sudo` 权限（要写 nginx 配置并 reload）
- 已在 Emby 4.10 上实际验证

### 部署安装

```bash
sudo ./install-theme-nginx.sh
```

安装器是**纯交互菜单，不接受任何命令行参数**（带参数运行会打印用法并退出）。按提示操作：

1. 选 `1) 安装主题`
2. 输入 nginx 站点配置文件路径，例如 `/etc/nginx/conf.d/emby.conf` 或 `/etc/nginx/sites-enabled/emby`；安装器据此推导上游地址、域名、`proxy_set_header` 块和 reload 命令
3. 确认资源目录：脚本会自己探测一个 nginx 读得到、且 `nginx -t` 能通过的位置（默认候选是站点配置目录下的 `.ves-theme/`；nginx 在容器里时会做宿主机 ⇄ 容器路径映射）
4. 勾选模块并回车，常用组合 `1 2 3`（探针 + 加载页 + 首页轮播）
5. 输入 `yes` 执行

资源目录结构：

```text
<资源目录>/
├── snippet.conf            # 注入规则，被 include 进站点配置
├── theme/<build_id>/       # 本次发布的 CSS / JS
└── backup/                 # 每次改动前的时间戳备份
```

### 日常维护

- **`2) 查看状态`** — 显示 build_id、已装模块、snippet 路径，以及线上 HTML 是否还带注入标记
- **`3) 卸载主题`** — 只删除自己创建的东西，站点配置恢复原状
- **升级** — 卸载后重新安装（选同样的模块），新的 `build_id` 会让浏览器自然拿到新资源
- **应急关闭** — 地址后加 `?ves=off`，或在控制台执行 `localStorage.setItem('ves_off','1')`，模块立刻停用

### 本地修改与验证

- 组件资源在 `components/<id>/`，脚本与样式直接编辑，没有打包步骤
- 语法检查：`node --check components/home/home.js`、`bash -n install-theme-nginx.sh`
- 端到端：起一个 nginx 容器 + 一个假上游（返回带 `</body>` 的 HTML），把仓库挂进去跑安装器，检查注入标记数、资源状态码、卸载后标记归零

## 验收

安装成功后打印四行校验结果，有一项失败就不算装好：

```text
--- 校验结果 ---
  注入标记 : 5 个 OK              # 每个模块的标签各出现一次，不多不少
  资源文件 : 200 / 399 B OK       # 逐个 GET，状态 200 且大小非 0
  入口脚本 : apploader.js × 1 OK  # Emby 自己的入口脚本引用次数不变
  注入耗时 : +0 ms OK             # 注入对首字节的影响
```

卸载后再跑一次校验，应显示 `注入标记 : 0（期望 0） OK`。

## CI 检查说明

> 详细的 CI 检查规则文档已独立维护，请参阅 [ci-checks.md](.github/docs/ci/ci-checks.md)。

## 相关链接

### 本项目

- [emby-theme-macos](https://github.com/VaillerTeeter/emby-theme-macos) — 本仓库
- [安装器交互界面设计](.github/docs/menu.md) — 改界面前先改这份文档

### Emby

- [Emby Server](https://emby.media/) — 目标服务

### 技术栈

- [nginx](https://nginx.org/) — 反向代理与 `sub_filter` 注入、`location` 直出静态资源
- Bash 3.2+ — 安装器（兼容 macOS 自带版本，无 bash 4 语法）
- 原生 HTML / CSS / JS — 主题资源，无构建、无打包

### CI / Lint 工具

推送 `master` 或发起 PR 时由 [lint.yml](.github/workflows/lint.yml) 跑 19 项检查，逐项说明见 [ci-checks.md](.github/docs/ci/ci-checks.md)。

- [markdownlint](https://github.com/DavidAnson/markdownlint) — Markdown
- [yamllint](https://github.com/adrienverge/yamllint) — YAML（宽松 + 严格两套配置）
- [jsonlint](https://github.com/prantlf/jsonlint) + [Prettier](https://prettier.io/) — JSON 语法与格式
- [ESLint](https://eslint.org/) + [Prettier](https://prettier.io/) — JavaScript
- [Stylelint](https://stylelint.io/) — CSS
- [Biome](https://biomejs.dev/) — JS/CSS 统一检查
- [ShellCheck](https://www.shellcheck.net/) + [shfmt](https://github.com/mvdan/sh) — Shell
- [taplo](https://taplo.tamasfe.dev/) — TOML
- [actionlint](https://github.com/rhysd/actionlint) — GitHub Actions 工作流
- [editorconfig-checker](https://github.com/editorconfig-checker/editorconfig-checker) — 行尾 / 缩进 / 编码
- [ls-lint](https://ls-lint.org/) — 文件命名
- [cspell](https://cspell.org/) — 拼写
- [Vale](https://vale.sh/) — 文档写作
- [commitlint](https://commitlint.js.org/) — 提交信息
- [Gitleaks](https://gitleaks.io/) — 密钥 / 凭据泄露
- [Semgrep](https://semgrep.dev/) — SAST
- [Trivy](https://trivy.dev/) — 依赖漏洞
- [Checkov](https://www.checkov.io/) — IaC / secrets

### 作者

- [GitHub Profile](https://github.com/VaillerTeeter)
