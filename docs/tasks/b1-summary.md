已修复，仅修改 `SQLiteRepositories.swift`。

- 从 `database.baseDir` 打开目录句柄，逐级使用 `openat` 和 `O_NOFOLLOW`，兼容 macOS 的 `/var` 系统符号链接。
- 删除前使用 `fstatat` 和 `AT_SYMLINK_NOFOLLOW` 确认目标为常规文件，再执行 `unlinkat`。

**验证结果：StorageTests 6/6 全部通过，退出码 0。** 已按指定命令执行，未修改其他文件。