# CI 检查说明

本仓库只有一条 CI 工作流：[lint.yml](../../workflows/lint.yml)。它检查的是**主题代码与配置本身**（Shell、JS、CSS、Markdown、YAML、JSON、TOML），Emby 的二进制与运行时不参与。

## 触发与闸门

- **触发**：`push` 到 `master`、向 `master` 发起的 `pull_request`
- **并发**：同一分支或 PR 只保留最新一次运行（`cancel-in-progress: true`）
- **权限**：全局 `contents: read`；`sast-scan` 额外需要 `security-events: write`
- **闸门**：`all-checks` 是唯一建议设为必须通过的状态检查。它 `needs` 全部 19 个 job，任意一个 `failure` 或 `cancelled` 即失败；被跳过的 job 视为通过

## 检查矩阵

| job | 工具 | 扫描范围 | 无文件时 | 配置文件 |
| --- | --- | --- | --- | --- |
| `markdown-lint` | markdownlint-cli2 | `**/*.md` | 不跳过 | [.markdownlint.json](../../../.lintrc/docs/markdown/.markdownlint.json) |
| `yaml-lint` | yamllint（宽松） | 全仓库 YAML | 不跳过 | [.yamllint.yml](../../../.lintrc/general/.yamllint.yml) |
| `yamllint-strict` | yamllint（严格） | `.github/` 以外的 YAML | 计数为 0 时跳过 | [.yamllint.yml](../../../.lintrc/data-formats/.yamllint.yml) |
| `json-lint` | jsonlint + prettier | `*.json` | 计数为 0 时跳过 | [.prettierrc](../../../.lintrc/frontend/prettier/.prettierrc) |
| `js-lint` | ESLint 8 + Prettier 3 | `*.js` `*.jsx` `*.mjs` `*.cjs` | 计数为 0 时跳过 | [.eslintrc-js.json](../../../.lintrc/frontend/javascript/.eslintrc-js.json) |
| `css-lint` | Stylelint 16 | `*.css` `*.scss` `*.sass` `*.less` | 计数为 0 时跳过 | [.stylelintrc.json](../../../.lintrc/frontend/css-styles/.stylelintrc.json) |
| `bash-lint` | ShellCheck + shfmt | `*.sh` `*.bash` | 计数为 0 时跳过 | [.shellcheckrc](../../../.lintrc/infrastructure/shell/.shellcheckrc) |
| `toml-lint` | taplo 0.9.3 | `*.toml` | 计数为 0 时跳过 | [taplo.toml](../../../.lintrc/data-formats/toml/taplo.toml) |
| `github-actions-lint` | actionlint 1.7.7 | `.github/workflows/*.yml` | 计数为 0 时跳过 | 无 |
| `editorconfig-lint` | editorconfig-checker | 全仓库 | 没有 `.editorconfig` 时跳过 | 根 [.editorconfig](../../../.editorconfig) |
| `ls-lint` | ls-lint 2.3.1 | 全仓库文件名 | 不跳过 | [.ls-lint.yml](../../../.lintrc/general/.ls-lint.yml) |
| `cspell-lint` | cspell 8.17.1 | `**`（排除 `.lintrc/**`） | 不跳过 | [cspell.json](../../../.lintrc/general/cspell.json) |
| `biome-lint` | Biome 1.9.4 | `*.js` `*.ts` `*.jsx` `*.tsx` | 计数为 0 时跳过 | [biome.json](../../../.lintrc/frontend/biome.json) |
| `vale-lint` | Vale 3.9.4 | `*.md` `*.rst` `*.adoc` `*.txt` | 计数为 0 时跳过 | [vale.ini](../../../.lintrc/docs/vale.ini) |
| `commitlint-lint` | commitlint 19.6.0 | PR 内的提交信息 | 非 PR 事件时跳过 | [.commitlintrc.cjs](../../../.lintrc/git/.commitlintrc.cjs) |
| `checkov-lint` | Checkov 3.2.346 | IaC 类文件 | 计数为 0 时跳过 | [checkov.yaml](../../../.lintrc/infrastructure/checkov.yaml) |
| `secret-scan` | Gitleaks | 全部提交历史 | 不跳过 | [.gitleaks.toml](../../../.lintrc/security/.gitleaks.toml) |
| `sast-scan` | Semgrep | 全仓库代码 | 不跳过 | [.semgrep.yml](../../../.lintrc/security/.semgrep.yml) |
| `dependency-scan` | Trivy（fs） | 依赖与配置 | 不跳过 | [.trivyignore](../../../.lintrc/security/.trivyignore) |

## 逐项说明

### markdown-lint

`DavidAnson/markdownlint-cli2-action@v24`，glob 为 `**/*.md`。运行前把 `.lintrc/docs/markdown/.markdownlint.json` 复制到仓库根目录作为 `.markdownlint.json`（CLI 自动发现）。行长度上限 400，表格与代码块不受限。

### yaml-lint

`ibiqlik/action-yamllint@v3`，扫描全仓库，使用宽松配置：行长度上限 200，允许 GitHub Actions 的 `on:` 键（`truthy.check-keys: false`）。

### yamllint-strict

`yamllint==1.35.1`，对 `.github/` 以外的 `*.yml` / `*.yaml` 使用严格配置并加 `--strict`（警告也算失败）：文档必须以 `---` 开头、缩进 2 空格、行尾不得有空白、行长度上限 120、文件末尾必须有换行。

当前实际被检查的是 `.lintrc/` 下的配置文件；`.github/` 由上面的 `yaml-lint` 负责。

### json-lint

两层检查：

1. `@prantlf/jsonlint@16.0.0` 语法校验，逐个文件运行，任一失败即退出 1
2. `prettier@3.4.2 --check` 格式校验

扫描 `*.json`，排除 `.github/`、`.vscode/`、`.lintrc/`、`node_modules/`、`vendor/`。

### js-lint

Node 22。安装 `eslint@8` 与 7 个插件（import、unicorn、sonarjs、security、promise、n、jsdoc）以及 `prettier@3`，然后：

- `prettier --config .lintrc/frontend/prettier/.prettierrc --check` 检查格式
- `eslint --max-warnings 0` 做静态分析（任何 warning 都算失败）

扫描范围排除 `.github/`、`.lintrc/`、`node_modules/`。

### css-lint

`stylelint@16` + `stylelint-config-standard` + `stylelint-config-recess-order`，使用 `.lintrc/frontend/css-styles/.stylelintrc.json`，`--allow-empty-input`。类名规则为 `^[a-z][a-z0-9-_]*$`，属性顺序按 recess 约定。

### bash-lint

`shellcheck --severity=style` + `shfmt -d -i 2 -ci -sr`：

- ShellCheck 运行前把 `.lintrc/infrastructure/shell/.shellcheckrc` 复制到根目录（`shell=bash`，仅排除 `SC2250`），**style 级别也要清零**
- shfmt 只做差异检查（`-d`），不做自动改写；缩进 2 空格、`case` 缩进、重定向符号前加空格

### toml-lint

`taplo 0.9.3`：`taplo check`（语法）+ `taplo fmt --check`（格式），配置 `.lintrc/data-formats/toml/taplo.toml`（列宽 120、2 空格缩进、对齐注释、保留末尾换行）。

### github-actions-lint

`actionlint 1.7.7`，扫描 `.github/workflows/*.yml`，同时安装 ShellCheck 以便检查 `run:` 块里的 Shell 片段。

### editorconfig-lint

`editorconfig-checker 3.0.3`（命令 `ec`），读取仓库根的 `.editorconfig` 校验行尾、缩进、末尾换行、字符集。

### ls-lint

`ls-lint 2.3.1`，配置 `.lintrc/general/.ls-lint.yml`。默认目录下：`.js` 允许 kebab-case 与 camelCase，`.css`、`.sh`、`.toml` 只允许 kebab-case，`.md` 允许 SCREAMING_SNAKE_CASE 与 kebab-case；`components/`、`.github/`、`docs/` 另有独立规则。

### cspell-lint

`cspell 8.17.1`，命令为 `cspell lint --config .lintrc/general/cspell.json --gitignore --exclude ".lintrc/**" "**"`。`words` 列表当前为空，`flagWords` 保留常见拼写错误；`minWordLength: 4`，单次最多报 50 条。

### biome-lint

`@biomejs/biome@1.9.4`，`biome check --config-path .lintrc/frontend/biome.json --diagnostic-level=warn .`。触发条件是仓库中存在 `.js` / `.ts` / `.jsx` / `.tsx`。

### vale-lint

`vale 3.9.4`，先 `vale sync` 拉取配置里声明的包（Microsoft、Google、write-good、proselint），再对 `*.md` / `*.rst` / `*.adoc` / `*.txt` 运行，`MinAlertLevel = suggestion`。

### commitlint-lint

仅在 PR 事件运行。安装 `@commitlint/cli@19.6.0`、`config-conventional@19.6.0`、`conventional-changelog-conventionalcommits@8.0.0`，然后逐条检查 `base.sha..head.sha` 之间的提交信息：

- 允许的 type：`feat` `fix` `docs` `style` `refactor` `perf` `test` `build` `ci` `chore` `revert` `security` `deps`
- subject 不得以句号结尾，长度 10–100 字符；header 最长 120
- 检查前会剥掉消息开头的 UTF-8 BOM（Windows 工具链容易写入）

### checkov-lint

`checkov 3.2.346`，配置 `.lintrc/infrastructure/checkov.yaml`。触发条件统计 `.tf`、`.yml`、`.yaml`、`Dockerfile*`、`*.bicep`、`*.json`（排除 `.git/`、`node_modules/`、`vendor/`、`.github/`、`.lintrc/`）；本仓库由 `.vscode/*.json` 满足该条件。

配置里只保留 `github_actions`、`secrets`、`sca_package` 三个框架，`--hard-fail-on CRITICAL`。

### secret-scan

`gitleaks/gitleaks-action@v3`，`fetch-depth: 0`（需要完整历史才能扫描所有提交），配置 `.lintrc/security/.gitleaks.toml`（默认规则集 + 通用 API key / secret 规则 + 允许清单）。

### sast-scan

`semgrep`（pip 安装最新版），同时加载本地规则与 6 个官方规则包：

```text
.lintrc/security/.semgrep.yml   # 本地规则，仅保留命中 JS/TS 的条目
p/owasp-top-ten
p/secrets
p/security-audit
p/r2c-security-audit
p/jwt
p/xss
```

以 `--error` 运行：命中即失败。

`.semgrepignore` 把 `.github/` 排除在扫描范围之外：本仓库的 workflow 按模板使用主版本标签（`actions/checkout@v7` 这类），没有钉到 commit SHA，供应链类规则（SHA 固定、dependabot 冷却期、`curl | sh`）因此不纳入门禁。JS / Shell / 配置文件照常扫描。

### dependency-scan

`trivy fs`（脚本安装最新版），`--vuln-type library --severity CRITICAL,HIGH,MEDIUM --exit-code 1`，忽略清单 `.lintrc/security/.trivyignore`（当前为空模板）。

### all-checks

`if: always()`，把 `needs.*.result` 序列化后检查是否含 `"failure"` 或 `"cancelled"`。它是唯一需要配置为必需的状态检查，其余 19 个 job 的状态变化不需要单独维护。

## 本地复现

```bash
# Markdown
npx markdownlint-cli2 --config .lintrc/docs/markdown/.markdownlint.json "**/*.md"

# YAML（宽松 / 严格）
yamllint -c .lintrc/general/.yamllint.yml .
yamllint -c .lintrc/data-formats/.yamllint.yml --strict ".lintrc/**/*.yml"

# Shell
shellcheck --rcfile=.lintrc/infrastructure/shell/.shellcheckrc --severity=style install-theme-nginx.sh
shfmt -d -i 2 -ci -sr install-theme-nginx.sh

# JS / CSS / JSON
npx prettier --config .lintrc/frontend/prettier/.prettierrc --check "components/**/*.js"
npx eslint --max-warnings 0 --config .lintrc/frontend/javascript/.eslintrc-js.json "components/**/*.js"
npx stylelint --config .lintrc/frontend/css-styles/.stylelintrc.json "components/**/*.css"
npx biome check --config-path .lintrc/frontend/biome.json --diagnostic-level=warn .

# TOML
taplo check --config .lintrc/data-formats/toml/taplo.toml .lintrc/**/*.toml

# 命名 / 拼写
npx @ls-lint/ls-lint --config .lintrc/general/.ls-lint.yml
npx cspell lint --config .lintrc/general/cspell.json --no-progress "**"

# 提交信息
npx commitlint --config .lintrc/git/.commitlintrc.cjs --from HEAD~1

# 安全
npx gitleaks detect --config .lintrc/security/.gitleaks.toml
semgrep --config .lintrc/security/.semgrep.yml --error .
trivy fs --severity CRITICAL,HIGH,MEDIUM --ignorefile .lintrc/security/.trivyignore .
```

## 维护约定

- 新增一种文件类型才有必要新增 job；没有对应文件时 job 会被 `if:` 跳过，但**不要为此保留用不到的配置**
- 一个检查要同时改三处：`.github/workflows/lint.yml`、`.lintrc/` 下的配置文件、本文档对应小节
- 新增 job 后必须把它加进 `all-checks.needs`，否则它失败不会拦住合并
- `.lintrc/` 只保留本仓库实际用得到的配置；删除配置前先确认没有 job 在无条件下引用它（例如 `markdown-lint`、`bash-lint` 的 `cp` 都是无条件执行）
