# 前端编码规范（`conventions/frontend.md`）

> 适用于管理后台与移动端 H5 / Web 应用（Vue 3 / React + TypeScript），对人类与所有 AI 工作者强制生效。

## 1. 目录与模块组织

```text
src/
├── api/            按业务模块拆文件（platform.ts、order.ts…），统一复用封装请求实例
├── types/          按模块拆类型定义，所有接口入参/响应结构必须显式声明
├── stores/         状态管理（如 Pinia useXxxStore.ts），一个 store 一个文件
├── views/          页面视图，按业务域分子目录
├── components/     公共可复用组件（PascalCase 命名）
├── composables/    组合式函数 / Hooks（useXxx.ts，camelCase 命名）
├── layouts/        页面布局壳
├── router/         路由与权限守卫
├── styles/         全局样式与设计 Token（如 tokens.css）
└── utils/          纯工具函数
```

- 多端工程（如管理后台 + H5）在真正出现请求层或类型大面积重复时，再用 `pnpm workspace` 抽共享包，避免过早抽象。

## 2. TypeScript 与数据安全

- **零 `any` 铁律**：ESLint 强制开启 `@typescript-eslint/no-explicit-any: error`（`guard.sh` 同步扫描增量代码）；不确定结构一律用 `unknown` 配合类型收窄。提交前 `pnpm lint && pnpm typecheck && pnpm test && pnpm build` 必须**零错误、零警告**。
- **64 位 ID 精度保护**：后端雪花 ID 一律按 **`string`** 存储、路由传参与比较，**严禁 `Number(id)` 或算术转换**。
- **金额计算安全**：接口金额统一为整数**分**，前端仅在展示层除以 100 格式化，严禁用 JS 浮点数在前端做金额累加或折扣试算（以服务端计价结果为准）。

## 3. 请求层、鉴权与环境配置

- **统一请求出口**：视图与组件**严禁直接调用 `axios` / `fetch`**，必须通过 `src/api/` 请求层：
  - 请求拦截器统一注入对应端 Token 与 `X-Request-Id` 请求头（严禁放入请求体）；多租户后台**严禁由前端传 `merchantId/tenantId`**。
  - 响应拦截器统一解包 `Result<T>`（`{ code, data, msg }`）：`code === 0` 直接返回 `data`（分页接口 `data` 对应统一 `PageResult<T>`：`{ list, total, pageNo, pageSize }`）；`401` 清理状态并跳登录；其他非 0 错误码默认全局 Toast 提示 `msg` 并抛出 `ApiError`（表单需就地展示错误时传 `{ silent: true }` 捕获处理）。
  - 下单、支付、审核、发货等关键写操作必须带防重锁与幂等键（`{ idempotent: true }`），且请求内容变更前重试复用同一幂等键。
- **环境配置拆分**：按 `.env.development`、`.env.production` 拆分环境变量，业务代码中严禁硬编码后端域名或端口。

## 4. 样式、单测与真实浏览器验收

- **Token 驱动样式**：颜色、圆角、字号、阴影统一使用 CSS 变量 / 设计 Token（如 `tokens.css` 或组件库主题变量），**严禁在业务组件样式里散落写死色值（`#xxxxxx` / `rgb(...)`）**。
- **组件单测零残留**：异步组件单测在 `afterEach` 中必须完整卸载实例、排空或清理未决定时器并恢复真实时钟，**严禁残留异步回调导致环境销毁后抛 `ReferenceError: window is not defined` 等未捕获异常**，严禁用固定 `sleep` 掩盖时序问题。
- **真实浏览器走查**：所有涉及界面的改动必须在真实浏览器（如本地 `ego-browser`）走通主流程、空状态与错误分支，确认页面无错位且控制台 **`0 console.error`**，并按 PR 模板规范留档截图。
