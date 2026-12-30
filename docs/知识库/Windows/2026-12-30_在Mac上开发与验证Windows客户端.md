# 在 Mac 上开发与验证 Windows 客户端

**状态为待定。** 已有可供评估的 Windows 电脑，尚未选定连接或构建方式。[Windows 工程](../../../apps/windows/README.md)只有预留说明，未配置远程访问、Windows 构建任务或云电脑。本文记录可选方案与验证方法，暂不排入开发计划。

## 如何连接已有电脑

| 场景 | 候选方式 | 使用条件 |
| --- | --- | --- |
| 同一可信局域网 | Mac 用微软 [Windows App](https://apps.apple.com/cn/app/windows-app/id1295203466?mt=12) 连接 Windows 的局域网 IPv4 地址或主机名 | 两台设备能互访，Windows 已开机且未休眠 |
| 经常切换网络 | 两端加入同一个 [Tailscale 私有网络](https://tailscale.com/docs/solutions/access-remote-desktops-using-windows-rdp)，在 Windows App 中保存 Windows 端的 Tailscale 地址或 MagicDNS 名称 | 两端在线且有访问权限。同一个连接可在家中和外出时使用 |
| 只需要编译和查看日志 | Windows 启用 [OpenSSH Server](https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh_install_firstuse)，从 Mac 使用 SSH 或 [VS Code Remote - SSH](https://code.visualstudio.com/docs/remote/ssh) | Windows 端有独立工作目录、匹配的 .NET SDK、Windows SDK 和 WinUI 构建工具。交互式界面需在已登录的桌面会话中测试 |

若选择远程桌面，先在 Windows 的「设置 → 系统 → 远程桌面」确认版本与允许登录的用户。专业版、企业版和教育版可作主机，家庭版不支持。保留网络级别身份验证，使用有权限的账户及其密码，Windows Hello PIN 通常不能用于远程登录。Mac 端选择「设备 → + → Add PC」，在 PC Name 填入上述地址。异地访问避免将 RDP 的 3389 端口直接映射到公网。参见[微软主机设置](https://learn.microsoft.com/zh-cn/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-access)和[外网访问建议](https://learn.microsoft.com/en-us/windows-server/remote/remote-desktop-services/remotepc/remote-desktop-allow-outside-access)。

如需要主机重启后仍可异地连接，再评估 [Tailscale 无人值守模式](https://tailscale.com/docs/how-to/run-unattended)和电源策略。首次验证可让 Mac 切换到手机热点，确认同一连接仍能登录。账号、地址、密码与密钥不写入仓库。

## 如何验证代码

[产品设计](../../产品设计/Windows/README.md)涉及静态壁纸、视频、托盘和多屏选择。候选技术沿用 C#、.NET 和 [WinUI 3](https://learn.microsoft.com/zh-cn/windows/apps/winui/)，通过 Win32 与桌面交互。可参考 Lively 的[桌面窗口处理](https://github.com/lively-community/lively/blob/core-separation/src/Lively/Lively/Core/WinDesktopCore.cs)。Explorer 的窗口层级可能随系统版本变化，需要实机验证。

1. **Mac 本地检查。** 将图库请求、缓存、选图规则和可独立测试的界面状态放到普通 .NET 类库。对该类库和测试工程执行 `dotnet build`、`dotnet test`，或用 `dotnet watch test` 持续运行。模拟播放器可验证切换静态图时的停止顺序。依赖 XAML 运行时的测试留在 Windows，参见[微软测试指南](https://learn.microsoft.com/en-us/windows/apps/develop/testing/)。
2. **Windows 编译。** 若要检查未提交的修改，可通过 SSH 在远端工作副本开发，或先将本次源码同步到专用目录再构建。核对构建输入和日志，避免覆盖另一端未提交的改动。也可在开发分支推送后用 [GitHub Actions](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/ci-for-winui3) 的 Windows 运行器编译 WinUI、执行适用的自动化测试并保留产物。结果仅覆盖对应提交。
3. **桌面验收。** 在目标 Windows 10、11 电脑上验证静态图设置、视频位于图标下方、切换后停止解码、Explorer 重启恢复、显示器断开重连及休眠唤醒。[远程桌面策略](https://learn.microsoft.com/windows/client-management/mdm/policy-csp-admx-terminalserver)可能隐藏壁纸。最终画面、多屏、GPU 占用与功耗在本机桌面确认。

## 已有电脑不可用时

备选包括本地 Windows 11 ARM 虚拟机、[无影个人版](https://help.aliyun.com/zh/edsp/getting-started/free-trial-for-new-users)、[天翼云电脑公众版](https://www.ctyun.cn/document/10026992/10027245)和 [Windows 365](https://www.microsoft.com/en-us/windows-365/business/windows-365-free-trial)。前两种国内个人云电脑的 Windows 镜像为 Server 系列，需先验证安装权限、可用空间和 WinUI 能否启动。若考虑[无影企业版的 Windows 11 Pro 镜像](https://help.aliyun.com/zh/wuying-workspace/user-guide/create-a-cloud-computer-3)，需核对自备许可条件。试用资格、地域、时长、到期扣费与数据保留规则按申请时的官方说明确认。
