# Clash 1.0.22 回环功能移植 · 无 Mac 云端打包

这个仓库是一个很小的 GitHub Actions 构建外壳：它拉取 `ProjectClash/Clash-Client` 的 1.0.22 对应提交 `58383bddf4ee3ff72976a70274bb4f575afe2423`，打上 `loopback-port.patch`，然后在一台安装了 Xcode 27 的 GitHub 托管 macOS 机器上编译出**未签名 iOS IPA**。

## 这个补丁做了什么

1.0.22 为了精简 iOS 设置，移除了 `tun.loopback-address`（回环地址）在 iOS 上的运行和界面支持。补丁把 1.0.20 时期仍存在、且与 1.0.22 其他改动不冲突的回环逻辑恢复，共 7 个文件：

| 文件 | 恢复内容 |
| --- | --- |
| `apple/ClashClient/Extension/ExtensionProvider.swift` | iOS 重新读取 `tun.loopback-address` 并生成 IPv4/IPv6 回环路由；`loopbackConfigured` 恢复为 `!v4Addr.isEmpty && !loopback4.isEmpty` |
| `apple/ClashClient/Sources/AppArchitecture/ProfileRoutingDomain.swift` | 恢复 iOS 下的回环地址校验与写入 `loopback-address` |
| `apple/ClashClient/Sources/ConfigStore/ConfigTransforms.swift` | iOS 恢复 `dropIPv6FakePoolBesideALoopbackAddress`（存在回环地址时移除 `dns.fake-ip-range6`）；同时**保留** 1.0.22 新增的 `x-clash-ip-rewrite` reflect 行清理 |
| `apple/ClashClient/Sources/ConfigUI/ConfigurationEditorSupport.swift` | 去掉 iOS 的字段隐藏逻辑（`hiddenOnThisPlatform` / `isHiddenOnThisPlatform`） |
| `apple/ClashClient/Sources/ConfigUI/ConfigurationEditorViews.swift` | 恢复不再按平台隐藏回环字段 |
| `apple/ClashClient/Sources/ConfigUI/ConfigurationObjectListViews.swift` | 恢复不再按平台隐藏回环字段 |
| `apple/ClashClient/Sources/ConfigUI/ProfileRoutingViews.swift` | iOS 设置界面的 Loopback Addresses 区块、校验、摘要与恢复默认项重新出现，并保留 1.0.22 的新 UI 文案与样式 |

补丁**不**回退 1.0.22 的其他功能（如新的界面文案、`x-clash-ip-rewrite` 清理等）。应用版本号在构建脚本里设置为 `1.0.22 (22)`（仓库默认的 `project.yml` 版本号停留在旧值 `1.0.9`，直接构建会显示旧版本）。

## 为什么用 GitHub Actions

本仓库的 `README.md` 要求 macOS + Xcode 27.0 或更高版本、Go 1.26.12、XcodeGen 和 Python + PyYAML。GitHub 的公共仓库可以免费使用 `xcode-27` 托管 runner，该镜像自带 macOS 27、Xcode 27 系列（默认 27.1）、Go 1.26.12 与 iOS 27 SDK，正好满足要求，不需要自己有 Mac。

## 怎么用（网页操作，无需本地装任何东西）

1. 在 GitHub 新建一个**公开（Public）**仓库（例如 `clash-loopback-build`），不要勾选 README。
2. 进入新仓库，点 **Add file → Upload files**，上传本目录里的 `loopback-port.patch`、`build-ipa.sh`、`README.md`，提交。
3. 点 **Add file → Create new file**，文件名填 `.github/workflows/build-unsigned-ipa.yml`，把本目录 `build-unsigned-ipa.yml` 的内容粘贴进去（也可以在本地解压后直接上传整个 `.github` 文件夹），提交。
4. 打开仓库的 **Actions** 页面，如果提示启用 workflows 就点启用；选择 **Build Clash 1.0.22 loopback unsigned IPA**，点 **Run workflow**。
   - 可选输入 `bundle_base` 填你自己的反域名（默认 `org.example.clash`，必须像 `org.example.clash` 这样带点）。
5. 等待约 20–40 分钟（第一次要现场编译 Clash 内核的 5 个 SDK 切片，较慢）。
6. 构建成功后取 IPA，二选一：
   - 仓库 **Releases** 页面下载 `Clash-1.0.22-loopback-unsigned.ipa`（公开仓库可直接下，无需登录）；
   - 或在这次 Actions 运行页面的 **Artifacts** 里下载 `Clash-1.0.22-loopback-unsigned-ipa`（登录状态下可下，压缩包内含 IPA 和 SHA-256）。
7. IPA 是**未签名**的，请用你的签名工具（如 ESign、爱思助手签名、Sideloadly、AltStore 等）自签后安装。IPA 内含主 App 和多个 App Extension（含 Network Extension `packet-tunnel-provider`），签名时请让主 App 与各扩展使用匹配的 Bundle ID、描述文件与 App Group `group.<bundle_base>`；若使用免费账号或签名工具不支持 Network Extension，可能无法启用 VPN 功能。

如果不用网页上传，也可以在本地解压本包后 `git init`、`git remote add origin <你的仓库>`、`git push`，或者在 Windows 上用 GitHub Desktop 把整个文件夹作为仓库内容发布。

## 文件说明

| 文件 | 作用 |
| --- | --- |
| `loopback-port.patch` | 针对 1.0.22 的 7 文件统一补丁（`git apply` 格式） |
| `build-ipa.sh` | 在 macOS 上一键：拉源码 → 检查并应用补丁 → 设置版本号 → bootstrap 内核 → xcodegen → `xcodebuild` 生成未签名 device app → 打包成 `Payload/Clash.app` 的 IPA |
| `build-unsigned-ipa.yml` | GitHub Actions 工作流（同时放在 `.github/workflows/` 下），runner 使用 `xcode-27` |
| `README.md` | 本说明 |

## 构建过程（等价的手动命令）

```bash
git clone --filter=blob:none --no-checkout https://github.com/ProjectClash/Clash-Client.git upstream-src
git -C upstream-src checkout --detach 58383bddf4ee3ff72976a70274bb4f575afe2423
git -C upstream-src apply --check "$PWD/loopback-port.patch"
git -C upstream-src apply "$PWD/loopback-port.patch"

cd upstream-src
python3 -m venv .build/python-env
source .build/python-env/bin/activate
python3 -m pip install PyYAML
brew install xcodegen   # 如果还没有
python3 scripts/bootstrap.py
python3 scripts/configure.py --bundle-base org.example.clash

xcodebuild -project apple/ClashClient/ClashClient.xcodeproj \
  -scheme ClashiOS -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/build/DerivedData" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  build
```

然后取 `build/DerivedData/Build/Products/Release-iphoneos/Clash.app`，放进 `Payload/Clash.app`，压缩 `Payload` 目录并改扩展名为 `.ipa`。

## 备注

- 未签名 IPA 不能直接安装，必须经过你自己的证书签名。
- 构建脚本在打补丁后会做断言检查：关键回环代码存在、1.0.22 的 `hiddenOnThisPlatform`/`isHiddenOnThisPlatform`/`droppingFieldsIOSDoesNotRun` 已全部清除，否则立刻失败。
- 构建失败时，Actions 页面的 `build-logs` artifact 会包含 `xcodebuild.log`、`bootstrap.log`、`configure.log`，方便定位。
- 若公开仓库里不想保留 Release，可删掉工作流最后一步，只从 Artifacts 取 IPA。
