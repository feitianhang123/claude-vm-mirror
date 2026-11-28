# Claude VM rootfs 镜像

借助 GitHub Actions 的海外服务器，中转下载 Claude Cowork 工作区所需的 `rootfs.vhdx.zst`，供无法访问 `downloads.claude.ai` 的网络环境使用。

## 背景

Claude Desktop 的 Cowork 功能依赖一个 Linux VM，其根文件系统需要从 `downloads.claude.ai` 下载。国内网络通常无法访问该域名，导致：

```
Failed to start Claude's workspace
Request error: net::ERR_CONNECTION_TIMED_OUT
```

仓库：`https://github.com/feitianhang123/claude-vm-mirror`

## 两个镜像工作流

| 工作流 | 用途 | Release tag |
|---|---|---|
| `mirror-rootfs.yml` | Cowork VM 根文件 `rootfs.vhdx.zst` | `vm-<bundle hash>` |
| `mirror-vm-kernel.yml` | VM 内核 `vmlinuz.zst` / `initrd.zst` | `vm-kernel-<bundle hash>` |
| `mirror-claude-code.yml` | Claude Code 二进制 `claude.exe.zst` / `claude.zst` | `claude-code-<版本号>` |

Claude Desktop 报 `Host Claude Code binary not available. Check that the download completed.` 时，说明它内置的 Claude Code 版本二进制没下载下来（同样因为 `downloads.claude.ai` 不可达），用第二个工作流解决。

## Claude Code 二进制的安装规则（已修正）

版本号和 manifest 硬编码在 `app.asar` 的 `WZe()` 里，搜索 `"version":"2.1.161","manifest"` 可提取。

**注意**：当前应用 `requiredVersion` 是纯版本号 `2.1.161`（无 hash 后缀）。`binaryExistsForTarget()` 检查的是**二级目录** + 一个 0 字节 `.verified`：

```
%LOCALAPPDATA%\Claude-3p\claude-code\2.1.161\claude.exe
%LOCALAPPDATA%\Claude-3p\claude-code\2.1.161\.verified        (0 字节)
%LOCALAPPDATA%\Claude-3p\claude-code-vm\2.1.161\claude
%LOCALAPPDATA%\Claude-3p\claude-code-vm\2.1.161\.verified      (0 字节)
```

不要放进 `<版本>\<commit前12位>\` 三级目录（那是旧版 2.1.317 带 hash 后缀时的结构），也不要给 `.verified` 写 commit 内容——写空文件即可。`.payload` 非必需。

下载 zst → 用 `zstandard` 解压 → 按上述规则放置。安装前先结束所有 `claude.exe` 进程。

## VM rootfs 安装的完整规则（关键）

bundle 目录：`%LOCALAPPDATA%\Claude-3p\vm_bundles\claudevm.bundle\`

VM 实际下载 **3 个文件**：`rootfs.vhdx`、`vmlinuz`（内核）、`initrd`。每个都需要「解压本体 + `.origin`」和「`.zst` 缓存 + `.zst.origin`」，四个 `.origin` 内容都必须等于**当前 bundle sha** `5680b11bcdab215cccf07e0c0bd1bd9213b0c25d`（无换行）：

```
rootfs.vhdx / .rootfs.vhdx.origin / rootfs.vhdx.zst / .rootfs.vhdx.zst.origin
vmlinuz     / .vmlinuz.origin     / vmlinuz.zst     / .vmlinuz.zst.origin
initrd      / .initrd.origin      / initrd.zst      / .initrd.zst.origin
```

其中 `vmlinuz`、`initrd` 的解压本体可由应用从 `.zst` 自动生成，但 `rootfs.vhdx` 建议手动放好（9.45 GB，从缓存解压需 ~34 秒）。

三个 `.zst` 压缩文件的 sha256 必须匹配应用内置值（否则即使有缓存也会判定无效并下载）：

| 文件 | 期望 sha256 |
|---|---|
| `rootfs.vhdx.zst` | `75ede0ee2b78517edcee01f8702fae14ec3c08263b1478b5edc7622f00c24f92` |
| `vmlinuz.zst` | `143f6e61fd2ea05fe631d3b8fb59879a28d7fba00f1e5be5ebcb1f0040e9980c` |
| `initrd.zst` | `a06d6301ef16479535b0a570b7cdc56c6c25fa4d9813a4c2385cc58b314c51f3` |

机制说明：

- 应用用 `$Bt()` 检查每个文件必须配 `.origin` 且内容等于 bundle sha，否则判定 `origin_missing`/`version_mismatch` 触发下载。
- VM 启动失败时会写 `.auto_reinstall_attempted` 并删除解压文件 + `.origin`（保留 `*.zst` 缓存）；因此缓存齐全时能从本地快速恢复。
- 应用校验的是**压缩文件** `.zst` 的 sha256，不是解压后的本体。

安装前删除 `.auto_reinstall_attempted`，并结束所有 `claude.exe` 进程。三个文件分别从对应 Release 下载（用 `gh-proxy.org` 加速）。

## 工作方式（rootfs）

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
