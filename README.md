# Claude 启动检测

在 macOS「应用程序」中点击 Claude 图标时，启动器先确认 Clash Verge 的 Mihomo 内核正在运行，且配置的 TUN 网卡已启用。它随后在 WebKit 中重新读取 [Net.Coffee Claude 检测页](https://ip.net.coffee/claude/)。

- Cloudflare、Claude 和 WebRTC UDP 的 IPv4 出口必须一致。
- Claude 出口须显示为支持地区。
- DNS 和 WebRTC UDP 须显示未检测到泄露，并返回实际出口。

检测失败或超时会显示原因，可修复后重新检测。启动器只在打开 Claude 前执行检查。

## 安装与恢复

需要安装原版 Claude、Clash Verge Rev 和 Xcode 命令行工具。安装时应退出 Claude，并用对 `/Applications` 有写权限的当前用户运行。

```sh
./manage.sh install
./manage.sh check
./manage.sh restore
```

`check` 运行检测并通过退出状态报告结果。`restore` 恢复原版启动入口。安装将带原始签名的 Claude 应用移至隐藏目录，现有会话、钥匙串和应用数据仍由原版 Claude 读取。应用更新后可用 `check` 确认检测入口是否仍在。

启动器依赖检测页当前的页面结构。检测页变更时，启动器可能需要更新。原版应用仍可经隐藏路径直接打开，因此这项设置适用于日常启动流程。
