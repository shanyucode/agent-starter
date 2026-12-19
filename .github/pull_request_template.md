## 关联
<!-- Closes #<issue> 或 Refs #<issue> -->

## 进度
<!-- 草稿期间每次 push 同步更新，确保中断后任意新会话只读此处即可接手 -->
- [ ] 
下一步：

## 改动
<!-- 按模块/切面列出核心改动、前后行为变化；若有偏离 SPEC 或待主人/架构师确认的方案，单独列出 -->
- 

## 验证数据
- **本地环境与全量验证**：<!-- 运行环境版本 + `./scripts/guard.sh` / 全量测试命令、模块数与用例统计（X run, 0 failures, Y skipped 原因） -->
- **变红验证（Red Proof，fix / 并发 / 权限必填）**：<!-- 回退旧代码或手工改坏被测逻辑后，具体哪个测试报了什么错；恢复后通过 -->
- **同族排查（Sibling Grep）**：<!-- grep 了哪些同构调用点/路由/端，确认未漏修 -->
- **线上 CI 与合并状态**：<!-- Checks 通过数，是否 MERGEABLE / CLEAN -->
- **未实测边界**：<!-- 如未连真实外部沙箱或特定 OS，如实写明，严禁隐瞒 -->

## 自查
- [ ] 符合 `SPEC.md` 边界与核心业务不变量；未擅改已冻结契约（有偏离已在 Issue/PR 说明并获确认）
- [ ] 改动严格收敛在目标模块范围，未顺手修改无关代码或历史已合并迁移脚本
- [ ] 本地秒级轻测全绿（如 Spock 数据驱动单测 + ArchUnit/XML 静态校验），权限/幂等/边界分支已覆盖；若有按需集成测试已注明
- [ ] 遵守 `AGENTS.md`、`LESSONS.md` 及对应端规范（`conventions/java.md` / `conventions/frontend.md`）：单文件 ≤ 2000 行、单 PR 非测试改动 ≤ 2000 行，无新增作弊豁免
- [ ] 若涉及前端页面改动，已完成真实浏览器走查并核对 `0 console.error`

## 截图
<!-- 纯后端改动写「无（纯后端变更）」。涉及界面必贴，且仓库内图片一律用已推送的 40 位 Commit SHA + ?raw=true（禁写分支名、相对路径或 raw.githubusercontent.com）：
![说明](https://github.com/<owner>/<repo>/blob/<40位commit_sha>/docs/screenshots/xxx.png?raw=true) -->
