# 签名与在线升级说明（Android）

## 1. 为什么以前每次升级都提示「签名不一致」

在 `android-v1.2.0` 及更早版本里，仓库没有配置发布签名 Secrets，GitHub Actions 的 workflow 写了：
「未配置 `ANDROID_KEYSTORE_*` 时回退到 debug 签名」。
而 GitHub 的云端 Runner 是**每次构建用完即销毁的临时机器**，每台机器自动生成的 `~/.android/debug.keystore`
都是随机新生成的一把密钥，证书有效期和指纹都不一样。实测 `android-v1.1.0` 与 `android-v1.2.0`
两个 APK 的签名证书 SHA-256 完全不同，Android 系统因此拒绝覆盖安装。

## 2. 修复方案（已生效）

1. **固定发布证书**：生成了一把 PKCS12 发布证书，以 **GitHub Actions Encrypted Secrets** 形式保存在仓库中：
   - `ANDROID_KEYSTORE_BASE64`（`.p12` 文件 Base64）
   - `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_PASSWORD`
   - `ANDROID_KEY_ALIAS`
   - 证书指纹 SHA-256：`B58FBAEE2D1366954DD6BA6CB33C552EF2B89BDC303B9217C988A297AED475B6`
2. **CI 硬约束，绝不回退**：
   - `.github/workflows/release-android.yml` 已删除「回退 debug 签名」分支。缺 `ANDROID_KEYSTORE_*` 时直接失败报错，绝不再产出随机签名的包。
   - 构建完成后增加 `Verify APK signature matches configured release key` 步骤，用 `apksigner verify --print-certs` 校验实际 APK 的证书指纹与固定密钥完全一致才允许发 Release。
3. **本地私钥安全**：
   - 本地 `mobile_app/android/key.properties` 与 `mobile_app/android/app/custom-service-release.p12` 已在 `.gitignore` 中排除，永不提交到公开仓库。
   - 请务必将 `custom-service-release.p12` 和密码另行离线备份（如加密云盘/U盘）。**万一密钥丢失，未来将无法继续给本包名覆盖签名升级。**

## 3. 旧版用户如何迁移到固定签名（只有最后一次需要卸载）

如果你的手机当前安装的是 `android-v1.2.0` 或更早版本，那么它与固定签名不同。
**Android 系统底层规定跨签名包不能直接覆盖安装（必须卸载旧包），任何 App 都无法绕过这一安全机制。**
为了让这次迁移清晰可控，新版 App 的升级页已经做了专门引导：

1. 首次先把新版 APK 安装上（这一步需要卸载一次旧版，请先确认记得登录密码；也可在 App 内「版本更新」页下载后自动导出到系统「下载」目录再点卸载）；
2. 卸载后装上新版本（固定签名版）；
3. **从此以后**，所有新版本都用同一把固定签名打包，App 内点「下载并在线升级」即可直接覆盖安装，**不再丢失登录状态、不再提示签名不一致**。

## 4. 在线检查与升级的实现方式

### 数据流
```
App（启动 4 秒后静默检查 / 「我的 → 版本更新」手动检查）
   │
   ├─ 首选：GitHub Releases API (api.github.com/repos/HebeDich/csma/releases)
   │     └─ 只挑 android-v* 标签中版本号最大的非草稿/非预发布 Release
   │     └─ 拉取该 Release 的 update.json（含 version_name/version_code/sha256/apk_size）
   │     └─ 失败/被 API 限流（国内移动网络常见）→ 自动回退：
   │
   ├─ 回退：请求 https://github.com/HebeDich/csma/releases/latest（不跟随 302）
   │     └─ 从 Location 头解析标签 android-vX.Y.Z，再拉 update.json
   │
   ├─ 版本比较（语义化版本 major.minor.patch + versionCode）→ 有新版本时弹提示框
   │
   └─ 用户点「下载并在线升级」：
         ├─ 流式下载 app-release.apk 到缓存目录 updates/*.part → 完成后改名为 .apk
         ├─ 流式计算 SHA-256，与 update.json 中的 sha256 严格比对（不一致立即删除报错）
         ├─ 原生桥读取 APK 包名与签名证书指纹做预检：
         │    · 包名必须等于 com.customservice.custom_service_app
         │    · 签名与当前已安装签名一致 → 校验「安装未知应用」权限 → 通过 FileProvider 调起系统安装器覆盖安装
         │    · 签名不一致（旧版迁移场景）→ 弹明确中文指引：一键导出到「下载」目录 → 卸载旧版 → 文件管理安装
         └─ 权限返回自动继续：用户去系统设置开启「安装未知应用」后回到 App，监听 resumed 自动继续拉起安装
```

### 关键文件
| 用途 | 文件 |
| --- | --- |
| CI 签名配置 + 固定签名校验 + 生成 `update.json` | `mobile_app/.github/workflows/release-android.yml` |
| Android Manifest（`REQUEST_INSTALL_PACKAGES`、`FileProvider`） | `mobile_app/android/app/src/main/AndroidManifest.xml` |
| `FileProvider` 授权目录（cache/files 下的 `updates/`） | `mobile_app/android/app/src/main/res/xml/update_file_paths.xml` |
| 原生安装/签名预检/导出到 Download 桥 | `mobile_app/android/app/src/main/kotlin/com/customservice/custom_service_app/AppUpdater.kt` |
| 原生通道注册（`com.customservice.app/update`） | `mobile_app/android/app/src/main/kotlin/com/customservice/custom_service_app/MainActivity.kt` |
| 版本解析与比较纯逻辑（单测覆盖） | `mobile_app/lib/api/update_logic.dart` |
| 检查更新、下载、SHA-256 校验、安装服务 | `mobile_app/lib/api/update_service.dart` |
| 升级页面（进度条/权限引导/签名迁移引导） | `mobile_app/lib/pages/update_page.dart` |
| 启动自动静默检查（12 小时节流） | `mobile_app/lib/widgets/update_prompt.dart` |

### 下载代理线路选择（国内加速）
- 「我的 → 版本更新」页面顶部新增**下载代理线路**卡片，支持：
  - **直连 GitHub**（默认）及 7 个常见公共 GitHub 加速节点（`gh-proxy.com`、`ghfast.top`、`hk.gh-proxy.com`、`ghproxy.net`、`gh.llkk.cc`、`gh.ddlc.top`、`v6.gh-proxy.com`）；
  - **自定义代理地址**（自动规范化补全 `https://` 与末尾 `/` 并校验格式）；
  - **一键测速**：并发探测各线路延迟与可用性；
  - **持久化生效**：所选代理保存在本地 `SharedPreferences`，自动应用于版本检查回退、`update.json` 拉取、APK 下载以及「复制代理下载链接」。
- **安全兜底**：无论走直连还是第三方代理下载，APK 下载完成后仍强制执行 `SHA-256` 完整性校验与原生包名/签名预检，代理异常返回错误页或被篡改时会立即拦截并提示切换线路。

### 后续发新版本操作步骤
1. 改代码并更新 `pubspec.yaml` 的 `version: X.Y.Z+N`（`N` 必须大于上一版，例如 `1.3.0+4` → `1.4.0+5`）；
2. 提交并推送到 `main`；
3. 打标签并推送：
   ```bash
   git tag android-v1.4.0
   git push origin android-v1.4.0
   ```
4. GitHub Actions 跑完后自动发布 Release（含 `app-release.apk` 和 `update.json`），所有在线的旧用户约 12 小时内（或手动进「我的 → 版本更新」）即可看到升级提示并一键覆盖安装。
