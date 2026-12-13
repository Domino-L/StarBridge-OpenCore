# 第三方媒体说明

当前公开测试版为 0.7.3。以下区分公开源码的素材边界与历史发行包的审计记录；
素材不会因为随客户端分发而自动获得开源许可。

StarBridge 的 Apache-2.0 开放源码包不包含舰船缩略图、舰船详情图和星系地图原图。
这些图片即使出现在 StarBridge 的内部工作区或官方客户端中，也不会因此自动采用 Apache-2.0。

## 0.7.2 起的官方安装包

0.7.2 及以后的官方安装包（0.7.2、0.7.2.1、0.7.3）都带有舰船图片、星系地图和首页视频。这是维护者为非商业测试版自行作出的决定，不代表已获权利人授权：舰船图片和星系地图来源是 RSI / Cloud Imperium 官方发布的图片，版权归原权利人；首页视频是维护者在游戏内录制，没有书面许可。这些素材不在公开源码中，也不采用 Apache-2.0。下面是历史版本的记录。

## 0.7.3 官方安装包

0.7.3 官方安装包另外带有来自 Star Citizen Fan Kit 的制造商标志，并显示 Fan Kit 声明。0.7.4 候选素材（`assets/ships/catalog-maker-*-mono.png`）所用的 18 家厂商标志均取自 RSI 官网公开活动页，保留原图轮廓并统一处理为单色，均不在 Fan Kit 素材包内。商标归各自权利人。公开源码不包含这些文件，公开版用文字显示制造商。

0.7.3 官方安装包另外带有舰船轮廓（`assets/ships/catalog-silhouettes.bin`）。这些轮廓由 StarBridge 根据舰船 3D 模型生成，轮廓本身对应 Cloud Imperium 的舰船设计。这是维护者为非商业版本自行作出的决定，不代表已获权利人授权。轮廓不在公开源码中，公开源码继续使用分类图标；3D 模型文件不进入任何仓库或安装包。如果权利人提出异议，我们会下架这些轮廓，客户端退回分类图标。

## 0.6.6.1 公开载荷

0.6.6.1 的公开安装包和更新包不包含来源或再分发权尚未核实的第三方舰船图片和星系地图。
对应页面可能显示应用自带占位图，不影响账号、舰队、房间、通讯和浮层的主要功能。

每个正式载荷必须包含通过状态的 `THIRD-PARTY-MEDIA-AUDIT.json`。对 0.6.6.1，该报告必须记录：

- `mode: payload`；
- `rightsStatus: not-included`；
- 受管媒体文件数为零；
- 受管媒体字节数为零；
- 载荷中不存在媒体登记文件或受管媒体目录。

## 经媒体审计的打包路径

这一节只适用于运行媒体审计的旧版 WPF 安装和更新脚本。0.7.2 起的 Flutter 官方安装包不走这条路径，见上面“0.7.2 起的官方安装包”。在这条路径上，只有同时满足以下条件，才可以恢复第三方媒体：

- 图片列入 `third-party-media-manifest.json`，且文件路径、大小和 SHA-256 完全一致；
- `third-party-media-sources.json` 中记录可追溯的来源、权利人、许可或书面授权；
- `rightsBasisType` 使用受控的可再分发权利依据类型，而不是 `unverified`；
- `evidencePath` 与 `evidenceSha256` 指向私有权利证据并通过审计；
- `permissionExpiresAt` 为空（长期有效）或仍在有效期内；
- `redistributionAllowed` 为 `true`；
- `allowedDistributionScopes` 包含 `official-binary`；
- 已记录审核人和审核日期。

来源或再分发权仍为待确认状态的图片，可以保留在私有工作区中继续整理和替换；
这条路径会主动阻止它们进入安装包。媒体审计报告是这条路径的载荷和发布证据的必需材料，
不能以人工确认或仅提供清单代替。

图片原权利人的权利不受 StarBridge 开放源码许可影响。清单中的哈希和路径仅用于核验官方客户端内容，
不构成对图片版权、商标或其他权利的主张。

## Third-party media

The Apache-2.0 source distribution does not include original ship images or
system maps. StarBridge 0.6.6 public installers and update archives also omit
all third-party media whose provenance or redistribution rights have not been
verified. The client may display built-in placeholders where no approved image
is available.

Every official 0.6.6 payload must include a passing
`THIRD-PARTY-MEDIA-AUDIT.json` with `mode: payload`,
`rightsStatus: not-included`, zero managed files, and zero managed bytes. The
release gate also rejects media registration files and managed media
directories from the payload.

The audited packaging path, used by the WPF-era installer and update scripts,
admits media only when it is declared in the exact-hash manifest and has a reviewed source record that explicitly permits
`official-binary` redistribution. Repository audits verify the private
evidence file, its SHA-256, and every path component; expired permissions are
rejected. Payload audits validate the same registration fields without
requiring private evidence to be distributed.

Media with unknown provenance does not pass that audited path. Flutter official
binaries from 0.7.2 on do not run it: they ship ship images, system maps and
home scene videos by the maintainer's own decision, which is not a grant of
rights. The ship images and system maps are images officially published by
RSI / Cloud Imperium. The copyright and other rights in third-party media remain with their respective
owners.
