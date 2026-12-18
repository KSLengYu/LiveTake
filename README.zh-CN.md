<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="LiveTake icon" />
</p>

<h1 align="center">LiveTake</h1>

<p align="center">
  把 Google Photos 里的安卓动态照片、苹果实况和原图存回 iPhone 系统相册，保留相机 EXIF 与实况效果。
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="https://github.com/KSLengYu/LiveTake/releases/latest">下载 IPA</a> ·
  <a href="LICENSE">Apache-2.0</a>
</p>

零第三方依赖的纯 SwiftUI 单 Target 工程，适配 SideStore 和 LiveContainer。

## 功能

- **原生相册与参数检视**：支持按全部、实况、LiveTake 相簿、视频或拍摄设备筛选，右侧时间轴滑块可上下快速定位并浮现拍摄日期气泡，网格多选批量收藏或删除，`PHLivePhotoView` 播放实况，查看完整照片与视频 QuickTime 参数（`H.264`/`HEVC` 编码、分辨率、帧率与相机参数）及 MapKit 拍摄位置。
- HEIF 参数编辑：可修改拍摄时间、MapKit 坐标、相机品牌与型号、镜头、光圈、快门、ISO、焦距等 EXIF 字段，保存为新的 `IMG_XXXX.HEIC` 写入系统相册，不覆盖原图。
- 按拍摄设备分类与图标样式：自动归类相册内的照片与视频机型，转换常见硬件代号（如 `DJI004` -> `DJI Osmo Action 5 Pro`、`22041211AC` -> `Redmi K50`、`WDY-AN00` -> `HONOR Play 40`），并在机身字段缺失时按 `LensModel` 保底识别；支持联网获取并本地缓存官方真实品牌标志或单机白底产品宣传图，也可在设置里换图或从相册自选替换。
- **Google Photos Picker API 直连**：使用 OAuth 2.0 PKCE 登录，通过 `=d` 拉原图并依次探测 `=dv` / `=d-mv` / `=mv` / `=m37` / `=m22` / `=m18` 视频流。
- **ZIP 与文件预览导入**：支持解压 `.zip`（STORE / DEFLATE / ZIP64）及导入成对的 `HEIC`/`JPG` + `MOV`，写入系统相册前先弹窗预览勾选；支持匹配 Google Takeout `.json` 回填原始拍摄时间与 GPS。
- **安卓 / 苹果实况还原**：支持 Pixel / Android `MotionPhoto v2`、`MicroVideo v1`、三星 `MotionPhoto_Data`（自动裁剪尾部 `SEFT`）及第三方 App 尾附 MP4；苹果双文件实况在标识符一致且无需补全元数据时走零重编码直通。

## 已知限制

- Google 在 2025 年 3 月下线了全库读取权限 `photoslibrary.readonly`，第三方应用只能通过 Picker 页面手动勾选。
- Google Photos Picker API 会在 `=d` 下载流中剥离 GPS 定位，且部分苹果双文件实况（如第三方工具生成的图）在 Picker API 下不返回伴随 `.mov`。要 100% 保留 GPS 或补齐 `.mov`，可在 `photos.google.com` 网页勾选下载 `.zip` 再导入 LiveTake。
- 在 LiveContainer 容器中运行使用时，需在 LiveContainer 长按 LiveTake 打开 **Fix File Picker**，并直接选取 `.zip` 或多选成对文件（LiveContainer 的底层 Hook 会改写目录选择器参数，无法直接把文件夹当对象选中）。

## 构建

本机装有 Xcode 时执行：

```bash
./build.sh
```

输出未签名的 `build/LiveTake.ipa`，可直接导入 SideStore、AltStore 或 LiveContainer。

## Google Photos Picker 凭据配置

1. 在 Google Cloud Console 新建项目，启用 **Google Photos Picker API**。
2. 将 OAuth 同意屏幕设为 External，把自己的 Google 账号加入 Test Users。
3. 创建 **iOS** 类型 OAuth 客户端 ID（Bundle ID 填 `com.KSLengYu.LiveTake`），复制 Client ID 粘贴进 LiveTake 设置页。
