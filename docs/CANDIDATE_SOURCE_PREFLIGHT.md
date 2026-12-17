# AH · 10.3 候选源码只读预检

检查的是**导出前的源文件字节**，不是 APK 或发布许可。工具只使用 Python 标准库，不改工程、不执行构建脚本、不查询 SDK/设备、不读取签名目录。没有验签、上机或授权结论。

## 冻结与复核

1. 在新建的隔离工作树检出已审查提交，记录提交号、Git 换行策略和引擎版本。下方 Windows 基线使用 `core.autocrlf=true`、仓内 `.gitattributes`，未另设 `core.eol`。用 `git ls-files --eol` 复核：脚本与 JSON 为 LF，导出预设、`.import` 和许可文本为 CRLF。**导入资源前**在静止的工程根执行下列命令。不要修改现有工作树的全局 Git 策略，也不要对结果归一化换行。
2. `report` 只做盘点，成功输出 `UNVERIFIED`。可选的第二行由 **PowerShell 7.4+** 将标准输出原字节另存到工程外的新文件，摘要走标准错误。由独立复核者确认来源、文件范围、计数和摘要，连同候选记录冻结。不要把刚对待验目录算出的值直接当作可信来源。
3. 在同提交、同策略的另一干净工作树运行第三行。变量来自预先留存的独立记录，清单使用本机绝对路径。`verify` 强制检查摘要与数量；附加清单必须先匹配两者，再逐项对比，最多列前十处差异。不附清单时仍核对整体摘要和计数。退出 0 表示所选命令成功，1 表示检查失败，2 表示参数错误。只有 `SOURCE VERIFIED` 表示源字节与给定指纹相符。

```powershell
python -B -X utf8 tests/verify_candidate_source.py report
python -B -X utf8 tests/verify_candidate_source.py report --list > $newManifest
python -B -X utf8 tests/verify_candidate_source.py verify --sha256 $trustedSHA --count $trustedCount --manifest $trustedManifest
```

范围与 [R 构建器](../tools/build_android_local_preview.ps1) 的 `Inputs` 一致：工程与预设、三份许可、资源、正式脚本/场景及指定 JSON。选中目录下匹配扩展名的隐藏开发文件也计入；新增文件会破坏原指纹。不检查仓外文件、未选后缀或实际导出内容。遇链接、重解析点或不安全路径会拒绝。请勿边修改边检查，此工具不锁定文件系统。

清单按项目相对路径的 Unicode 码点升序，每行是小写 SHA-256、两个空格、使用 `/` 的 NFC 路径和 LF，整体 UTF-8 无 BOM。文件摘要按原始字节计算。这里沿用 R 的选取规则，不复用其排序、版本号、1,521 项旧指纹或签名流程。

## 历史对照，不是后续候选的指纹

- AB `9fe1834` 的独立 Windows 新检出：1,539 项，`158a9908efb567c8a18039d75e11bf0b9d915a210fd0efc036c90d4339640c91`。
- 旧 `Play-AB/manifest.sha256` 原文件 SHA-256 为 `882e50163f8d3f0c84fac5c0bbdc2524d83811fb5144d5842aaf7ba8e9d3cbe4`，不是本工具的输入格式。仅按策略筛出其 `game/` 下 1,538 个输入、去掉此前缀、实核每项，再补 AB 原预设（`21b80d7f9b6e77cfa4a5f16d833fb45deb58ba4fd3d53370f41bda27388b597d`），规范摘要为 `717d6d80a94cae62c3040d7635b05a9e80b914f2e21be0b5332a26e42cd98f2a`。两者相差 674 份 `.import` 和两份 Godot 许可的 LF/CRLF；旧证据在新检出上应被拒绝。

源码或检出策略变更后重新独立冻结。另验[素材授权](ASSET_PROVENANCE.md)、实际安装包及[真机流程](PREVIEW_ANDROID_MANUAL.md)。
