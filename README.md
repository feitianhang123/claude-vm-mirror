# Claude VM rootfs 镜像

用于在无法访问 `downloads.claude.ai` 的网络环境中，借助 GitHub Actions 的海外服务器中转下载 Claude Cowork 工作区所需的 `rootfs.vhdx.zst`。

## 背景

Claude Desktop 的 Cowork 功能依赖一个 Linux VM，其根文件系统文件 `rootfs.vhdx` 需要从 `downloads.claude.ai` 下载（约 1 GB 以上）。国内网络通常无法访问该域名，导致报错：

```
Failed to start Claude's workspace
Request error: net::ERR_CONNECTION_TIMED_OUT
```

本仓库用 GitHub Actions 在海外服务器下载该文件，发布到 GitHub Release，再从本地拉取。

## 首次设置（只需一次）

### 1. 创建仓库

在 GitHub 网页上新建一个公开仓库，例如 `claude-vm-mirror`。

### 2. 上传工作流文件

把本目录下的 `.github/workflows/mirror-rootfs.yml` 上传到新仓库的相同路径：

```
.github/workflows/mirror-rootfs.yml
```

可以通过网页 "Add file → Create new file" 创建，也可以本地 git push。

### 3. 触发下载

1. 打开仓库的 **Actions** 标签页
2. 左侧选择 **Mirror Claude VM rootfs**
3. 点击 **Run workflow**
4. `bundle_version` 保持默认值即可（这是你当前 Claude 需要的版本）。如果以后 Claude 升级后再次报错，从日志里找新的 hash 填进去：

   ```
   %LOCALAPPDATA%\Claude-3p\logs\cowork_vm_node.log
   ```

   搜索 `Bundle version:` 后面那串 40 位十六进制字符。
5. 点击 **Run workflow**，等待任务完成（下载 1 GB+ 文件，取决于网速，通常几分钟）

### 4. 获取文件

任务完成后，打开仓库的 **Releases**，下载 `vm-<版本号>` 那个 Release 里的两个文件：

- `rootfs.vhdx.zst`（主文件）
- `rootfs.vhdx.zst.sha256`（校验文件）

国内访问 GitHub Release 如果较慢，可以使用 gh-proxy 类镜像，例如把下载链接的域名替换为 `gh-proxy.com` 等公共加速前缀。

## 本地安装

### 方式一：自动脚本（推荐）

以管理员身份打开 PowerShell，运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install-rootfs.ps1 `
  -ReleaseTag "vm-5680b11bcdab215cccf07e0c0bd1bd9213b0c25d"
```

脚本会完成：下载 → SHA256 校验 → 解压 → 清理损坏残片 → 放到正确目录。

### 方式二：手动操作

1. 停止所有 Claude 进程（任务管理器结束 `claude.exe`）

2. 安装 zstd 解压工具（二选一）：
   - `pip install zstandard` 然后用 Python 解压
   - 或从 GitHub 下载 zstd 的 Windows 二进制

3. 解压：

   ```powershell
   python -c "import zstandard,sys; d=zstandard.ZstdDecompressor(); d.copy_stream(open('rootfs.vhdx.zst','rb'), open('rootfs.vhdx','wb'))"
   ```

4. 放到 bundle 目录：

   ```
   %LOCALAPPDATA%\Claude-3p\vm_bundles\claudevm.bundle\
   ```

5. 删除两个损坏标记文件（如果存在）：

   ```
   rootfs.vhdx.zst.*.partial
   .auto_reinstall_attempted
   ```

6. 重新启动 Claude Desktop，工作区应该能正常启动

## 注意事项

- GitHub Release 单文件上限为 2 GB。如果 rootfs 压缩后超过此大小，需要改用分片上传（把文件 `split` 后分别上传，本地再合并）
- 公开仓库的 Release 下载不计入私有流量，适合国内访问
- 该文件是 Anthropic 官方签名的 VM 镜像，脚本只做校验不做修改
- 如果 Claude 升级后工作区再次报错，重复步骤 3-4，用新的 `bundle_version`

## 文件说明

```
.github/workflows/mirror-rootfs.yml   GitHub Actions 工作流
install-rootfs.ps1                    本地下载与安装脚本
README.md                             本文档
```
