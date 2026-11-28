# Claude VM rootfs 镜像

借助 GitHub Actions 的海外服务器，中转下载 Claude Cowork 工作区所需的 `rootfs.vhdx.zst`，供无法访问 `downloads.claude.ai` 的网络环境使用。

## 背景

Claude Desktop 的 Cowork 功能依赖一个 Linux VM，其根文件系统需要从 `downloads.claude.ai` 下载。国内网络通常无法访问该域名，导致：

```
Failed to start Claude's workspace
Request error: net::ERR_CONNECTION_TIMED_OUT
```

仓库：`https://github.com/feitianhang123/claude-vm-mirror`

## 工作方式

- 工作流 `.github/workflows/mirror-rootfs.yml` 在推送到 `main` 时自动运行，也可在 Actions 页面手动触发。
- 它在海外 runner 上下载约 **2.34 GB** 的 `rootfs.vhdx.zst`，计算 SHA256，然后切成 **600 MB 的分片**，发布到 GitHub Release（绕开单资产 2 GB 限制）。
- Release 里包含 `manifest.sha256`（整文件 + 各分片校验值）和 4 个分片文件。

## 重新下载

如需换版本：从 `%LOCALAPPDATA%\Claude-3p\logs\cowork_vm_node.log` 里找 `Bundle version:` 后的 40 位 hash，然后在 Actions 页面手动运行 workflow 并填入。默认值为当前版本 `5680b11bcdab215cccf07e0c0bd1bd9213b0c25d`。

## 本地安装

在管理员 PowerShell 中运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-rootfs.ps1 `
  -ReleaseTag "vm-5680b11bcdab215cccf07e0c0bd1bd9213b0c25d"
```

脚本会完成：下载 manifest + 分片 → 逐片 SHA256 校验 → 拼接 → 整文件 SHA256 校验 → 用 Python `zstandard` 解压 → 结束 Claude 进程 → 备份清理残片 → 安装 `rootfs.vhdx`。

如果 GitHub 下载慢，可加公共加速前缀（按需替换为你信任的服务）：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-rootfs.ps1 `
  -ReleaseTag "vm-5680b11bcdab215cccf07e0c0bd1bd9213b0c25d" `
  -ProxyPrefix "https://gh-proxy.org/"
```

校验通过后下载的残片会保留在 `%TEMP%\claude-rootfs-mirror`，确认 Claude 工作区正常后可手动删除以释放空间。

## 手动步骤

1. 下载 Release 中的 `manifest.sha256` 和所有 `rootfs.vhdx.zst.partNNN`。
2. 拼接（PowerShell）：
   ```powershell
   $out = [IO.File]::Create('rootfs.vhdx.zst')
   Get-ChildItem 'rootfs.vhdx.zst.part*' | Sort-Object Name | ForEach-Object {
     $s = [IO.File]::OpenRead($_.FullName); $s.CopyTo($out); $s.Dispose()
   }
   $out.Dispose()
   ```
3. 核对 SHA256：`Get-FileHash rootfs.vhdx.zst -Algorithm SHA256`。
4. 解压：`pip install zstandard` 后运行
   ```powershell
   python -c "import zstandard; d=zstandard.ZstdDecompressor(); d.copy_stream(open('rootfs.vhdx.zst','rb'), open('rootfs.vhdx','wb'))"
   ```
5. 结束所有 `claude.exe`，把 `rootfs.vhdx` 放到
   `%LOCALAPPDATA%\Claude-3p\vm_bundles\claudevm.bundle\`。
6. 删除该目录下的 `rootfs.vhdx.zst.*.partial` 和 `.auto_reinstall_attempted`（先备份）。
7. 重新启动 Claude Desktop，打开 Cowork 任务验证。

## 注意事项

- 该文件约 2.34 GB，解压后更大；请预留至少 8 GB 可用空间。
- 文件来自 Anthropic 官方下载地址，脚本只做校验与拼接，不修改内容。
- Claude 是 MSIX 应用，如工作区仍无法启动，还需以管理员身份执行：
  ```powershell
  CheckNetIsolation.exe LoopbackExempt -a -n=Claude_pzs8sxrjxfjjc
  ```
- 另外记得在 cc Switch 中把失效的 `MiniMaxAI/MiniMax-H3` 换成可用模型，例如 `deepseek-ai/DeepSeek-V4-Flash`。
