# 开箱即用沙箱运行时（预置资源）

本目录用于随 App 打包 Linux 用户态沙箱运行时，使移动端首次启动即可离线初始化，
无需联网下载约 30 MB 的 rootfs。目录为空时，`ProotSandbox` 会自动回退到镜像下载
（原行为），因此不影响离线构建。

要启用开箱即用，请在有网络的构建机执行（从仓库根运行）：

```bash
bash scripts/fetch_sandbox_assets.sh
```

脚本会把以下三个真实二进制/镜像放入本目录，并用 proot_sandbox.dart 中的固定
SHA256 逐一校验，任一不符即拒绝打包（不伪造产物）：

- `proot` — 231,416 B，sha256 6bb2cb176d4a617fc0c4cd1a948075bc5ff1ddaf9ece306df0f2f0b52dbc8547
- `libtalloc.so.2` — 75,648 B，sha256 81500585cc2dacbe1bdb687e0dd26e9c89cedbbcf0e609c5b905cc4705fabdd6
- `ubuntu-base-rootfs.tar.gz` — 29,936,675 B（Ubuntu 24.04 base arm64）
- （可选 alpine 变体）`alpine-minirootfs.tar.gz` — 3,947,906 B

注意：这些是 GPL/上游发行资源，随包分发前请确认许可证合规（见 LICENSE 与
third_party 归属）。体积增加约 30 MB。
