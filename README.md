<p align="center">
  <img src="Kilowise/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="168" alt="Kilowise 图标">
</p>

<h1 align="center">Kilowise</h1>

<p align="center"><strong>开源、只读的 TeslaMate iPhone / iPad 客户端</strong></p>

<p align="center">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white">
  <img alt="iOS 18+" src="https://img.shields.io/badge/iOS-18%2B-000000?logo=apple">
  <img alt="License: AGPL v3" src="https://img.shields.io/badge/License-AGPL%20v3-blue.svg">
  <img alt="No tracking" src="https://img.shields.io/badge/tracking-none-1f9d55">
</p>

Kilowise 读取你自建的 [TeslaMate](https://github.com/teslamate-org/teslamate) 数据：车现在在做什么、记录下来的每一次行程和充电，以及这些历史反映出的电池状况、常去的地方和花费。

手机直接连你自己的服务器。没有开发者云服务、广告、统计 SDK 或追踪，App 也没有任何向车辆发送指令或唤醒车辆的能力。

> [!IMPORTANT]
> **非官方社区软件。** 与 TeslaMate 项目、Tesla, Inc. 以及 Tessalytics 项目均无关联，也未获其认可或支持。"TeslaMate"、"Tesla"、"Tessalytics" 是各自所有者的商标，这里只用来说明本软件连接什么、源自哪里。

> [!IMPORTANT]
> **只有 TeslaMate 是不够的。** Kilowise 通过 [Tessalytics Backend](https://github.com/echo-cool/tessalytics-backend) 读取数据。这是一个只读 API 服务，部署在 TeslaMate 旁边即可，可以放进同一个 Docker Compose。

## 来源

Kilowise 是 [Tessalytics for iOS](https://github.com/echo-cool/tessalytics-ios)（作者 Yuyang Wang 及贡献者）的修改版，按同一许可证 AGPL-3.0-or-later 发布。2026 年 12 月起，在原项目基础上重做了全部页面，并改名独立维护。详见 [NOTICE](NOTICE)。

## 三个标签页

### 车辆

<p align="center">
  <img src="docs/images/parked.png" width="200" alt="停车：电量、续航、锁车、空调、位置和胎压">
  <img src="docs/images/charging.png" width="200" alt="充电：到达上限的时间，实测与预测曲线">
  <img src="docs/images/driving.png" width="200" alt="行驶：速度、功率和已走路线">
  <img src="docs/images/live-map.png" width="200" alt="全屏实时地图">
</p>

一张随车辆状态变化的卡片：

1. **停车**：电量、续航和充电上限，是否锁车、哨兵模式、车内外温度和停车位置。车辆休眠时显示最后一次读数及其时间。
2. **充电**：什么时候到达上限、一小时后的电量，以及实测与预测合在一起的充电曲线。
3. **行驶**：速度、功率与能量回收、已走路线，以及带实时仪表的全屏地图。后端把 TeslaMate 的 MQTT 推送转成 SSE，画面跟着车动，而不是定时刷新。

卡片下方是四轮胎压（含车辆自身的告警）和最近一次行程或充电。服务器上有多台车时，顶部可以切换。

### 记录

<p align="center">
  <img src="docs/images/drives.png" width="200" alt="按天分组的行程列表">
  <img src="docs/images/drive-detail.png" width="200" alt="单次行程：路线、数据和图表">
  <img src="docs/images/charges.png" width="200" alt="按天分组的充电列表">
  <img src="docs/images/charge-detail.png" width="200" alt="单次充电：功率和电量随时间变化">
</p>

行程和充电按天排列，带汇总、搜索和筛选，覆盖全部已同步的历史，离线也能用。点开一条可以看路线或曲线以及背后的每个数字；分享按钮会生成一张摘要图。

### 洞察

<p align="center">
  <img src="docs/images/insights.png" width="200" alt="洞察：足迹、电池健康、充电和驾驶">
  <img src="docs/images/footprint.png" width="200" alt="全屏足迹地图">
  <img src="docs/images/battery.png" width="200" alt="电池健康">
  <img src="docs/images/ledger.png" width="200" alt="充电账本">
</p>

可选最近 30 天、今年或全部：

1. **足迹**：开过的每条路都画在全屏地图上，地点可按次数、最近或距离排序，也能搜索。
2. **电池健康**：估算的容量和满电续航与新车时的对比，以及停放时的掉电。
3. **充电账本**和**驾驶能耗**：按天或按月的花费、电量、里程和能耗。

## 其他功能

1. **发送到车**：在足迹地图上选一个地点，点 **Send to car**，在分享面板里选 Tesla App 即可把目的地发到车机导航。走的是 Tesla App 自带的分享扩展，不需要 Tesla 账号或令牌。
2. **充电预测**：不内置任何充电曲线。10 kW 以下按直线估算；10 kW 以上用这台车以往快充时学到的衰减曲线；还没学到时按当前功率和车辆自报的剩余时间拟合。学到的曲线只留在本机。详见 [Estimates and checks](docs/intelligence.md)。
3. **语言与单位**：English、Deutsch、Français、日本語、简体中文、繁體中文，在 **Settings → Look & units** 切换，立即生效。单位可选跟随车辆、公制或英制，数值会真正换算。
4. **演示模式**：首次启动点 **Explore Demo**，不需要车、服务器或网络，App 会在本机生成约两个月的演示数据，全程有标注。
5. **网页面板配对**：在 **Settings → Paired browsers** 扫描 [网页面板](https://github.com/echo-cool/tessalytics-web) 上的二维码，经 Face ID 确认后，该浏览器获得只读访问，且看不到 App 的服务器令牌。
6. **通知**：低电量、充电完成、软件更新和能耗异常，都在本机生成。

## 安装到 iPhone

本项目不上架 App Store，用 GitHub Actions 打包后自行签名安装。

1. 在仓库的 **Actions → Build iOS IPA → Run workflow** 手动运行，或执行 `gh workflow run main.yml --ref main`。
2. 运行完成后下载产物 `Kilowise-unsigned-ipa`，解压得到 `Kilowise-unsigned.ipa`。
3. 这是未签名的 IPA，用 Sideloadly、AltStore 等工具以你自己的 Apple ID 签名后安装。

自签名的说明：

1. 免费 Apple ID 签的包 7 天后过期，需要重新签名；付费开发者账号可用一年。
2. 自签名通常拿不到 iCloud 权限，服务器列表只保存在本机，不会跨设备同步；其余功能不受影响。

也可以用 Xcode 直接装：打开 `Kilowise.xcodeproj`，在 Signing 里选你自己的团队，必要时改包名（默认 `io.github.johnyang007.kilowise`），然后运行到真机。工程里没有设置签名团队。

## 部署后端

```text
Tesla 车辆
    ↓
TeslaMate ── PostgreSQL 历史数据
    │
    └────── MQTT 实时快照
                 ↓
      Tessalytics Backend
                 ↓
           带认证的 HTTPS
                 ↓
              Kilowise
```

1. 按 [Tessalytics Backend](https://github.com/echo-cool/tessalytics-backend) 的说明，把它作为一个服务加进 TeslaMate 的 Docker Compose。
2. 公网部署请用域名加 HTTPS 反向代理（Caddy、nginx、Traefik 等），并使用足够强的 Bearer 令牌；也可以只走 Tailscale、WireGuard 等私有网络。
3. 不要把 PostgreSQL、MQTT、Tesla 令牌或未加保护的 API 暴露到公网。

完整的安全与反向代理说明见 [Backend setup](docs/backend-setup.md)。

## 连接 App

1. 打开 Kilowise，点 **Configure server**（或先点 **Explore Demo** 试用）。
2. 填写名称和后端地址。这里填 Tessalytics Backend 的地址，不是 TeslaMate 的 4000 端口或 Grafana 的 3000 端口。
3. 认证方式选 Bearer token（或你的反向代理要求的方式）。只有刻意搭建的私有网络才不用认证。
4. 点 **Test Connection**，App 会检查连通性、凭据、接口兼容性和车辆列表，通过后保存。

凭据存放在 iCloud 钥匙串，不写入数据库或偏好设置。远程地址强烈建议用 HTTPS；HTTP 只有在明确打开 **Allow insecure HTTP** 后才可用，App 会提示凭据和位置数据将以明文传输。

## 隐私与安全

1. 没有 Kilowise 云服务、账号、广告、遥测或统计 SDK。
2. 只读：不发送车辆指令，不唤醒车辆。
3. 历史记录用 SwiftData 缓存在本机，供离线查看。
4. 诊断导出会去掉令牌、VIN 和坐标。
5. 从不绕过 TLS 证书校验。
6. 摄像头只用来读配对二维码，不保存图像，也不上传。

详见 [隐私说明](PRIVACY.md) 和 [安全说明](SECURITY.md)。

## 开发

使用 Swift 6、SwiftUI、Observation、结构化并发、URLSession、SwiftData、MapKit、Swift Charts、UserNotifications、Security、XCTest 和 XCUITest，没有第三方运行时依赖。需要 Xcode 16 或更高版本。

```text
SwiftUI 页面
    ↓
数据仓库与分析 ─── SwiftData 离线缓存
    ↓
后端客户端 ─────── 钥匙串凭据
    ↓
URLSession
```

1. Xcode 工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 从 `project.yml` 生成，已提交进仓库；改了 `project.yml` 或增删文件后运行 `xcodegen generate`。
2. 测试和截图工作流都只能手动触发（**Actions → Tests / Screenshots → Run workflow**），推送和 PR 不会自动运行。
3. 本地运行测试：

```sh
xcodebuild -project Kilowise.xcodeproj \
  -scheme Kilowise \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  test
```

更多文档：

1. [Architecture](docs/architecture.md)
2. [API compatibility](docs/api-compatibility.md)
3. [Estimates and checks](docs/intelligence.md)
4. [Design system](docs/design-system.md)
5. [Testing](docs/testing.md)

欢迎提 issue 和 PR，请先看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 已知限制

1. 实时状态的新鲜度取决于 TeslaMate，可能是最近一次轮询的结果。
2. 历史分页没有总数，判断"到底了"靠推断。
3. 不同 TeslaMate 版本和安装提供的字段不完全一样。

## 许可

Kilowise 是自由软件，按 [GNU Affero General Public License 第 3 版或更新版本](LICENSE) 发布。你可以使用、研究、修改和分享；如果把修改后的版本作为网络服务提供给他人，需要向他们提供相应源码。来源与修改说明见 [NOTICE](NOTICE)。
