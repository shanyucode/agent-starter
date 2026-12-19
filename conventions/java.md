# Java 后端编码规范（`conventions/java.md`）

> 对人类与所有 AI 工作者强制生效；能静态检查的规则由 `./scripts/guard.sh` 与 ArchUnit 在提交及 CI 阶段零豁免拦截。

## 1. 模块划分与标准包列表参考

### 1.1 仓库与业务模块包结构
多模块工程按 `common`（纯技术底座）+ `module-*`（业务模块）+ `app`（启动组装、Flyway 迁移、全局 ArchUnit）划分；单模块工程同样在根包下按 `common` 与各业务域分包。用不到的子包不建，包名全小写，**彻底禁止使用 `internal` 平铺包**：

```text
com.<org>.<module>/
├── api/                  对外契约：其他模块唯一允许依赖的包
│   ├── XxxApi.java           跨模块调用接口
│   ├── dto/                  跨模块传输对象（严禁混用 Controller 的 ReqDTO/RspDTO）
│   ├── event/                领域事件 / MQ 消息体
│   └── XxxErrorCode.java     本模块业务错误码枚举（实现公共 ErrorCode）
├── controller/           XxxController：参数校验 → 调 Service → 返回 Result<XxxRspDTO>
├── service/              XxxService 接口（一个业务能力一个接口）
│   └── impl/             XxxServiceImpl；跨模块契约实现命名 XxxApiImpl 也放此处
├── mapper/               XxxMapper（继承 BaseMapper<Xxx>，对应 resources/mapper/<module>/XxxMapper.xml）
├── model/                数据库实体（继承 BaseEntity 或 TenantEntity，一张表一个类）
├── dto/                  Controller 入参 XxxReqDTO / XxxPageReqDTO、出参 XxxRspDTO（单类单文件）
├── bo/                   Service 内部业务组装对象 XxxBO
├── enums/                本模块业务枚举
├── convert/              XxxConvert（model / bo / dto 静态集中转换）
├── config/               模块配置类、拦截器、@ConfigurationProperties
├── job/                  定时任务 XxxJob
└── mq/                   消息消费者 XxxConsumer
```

### 1.2 `common` 公共底座标准包列表
公共技术能力按子包职责拆分（内部同样接口与实现分离），**只放通用基础设施与通用错误码（`10xxxx`），严禁往 `common` 堆业务 DTO 或业务错误码**：

```text
com.<org>.common/
├── web/                  Result<T>、PageReqDTO、PageResult<T>、GlobalExceptionHandler、UnifiedErrorController、RequestIdFilter
├── error/                ErrorCode 接口、CommonErrorCode（10xxxx）、BizException
├── json/                 LongToStringSerializer（64位整型转字符串）、统一时区与时间格式 Jackson 模块
├── data/                 BaseEntity（id/createdAt/updatedAt/deleted）、TenantEntity、审计字段自动填充
├── security/             LoginUser、TokenService、认证过滤器与权限注解（按需）
├── tenant/               TenantContext、严格多租户 SQL 拦截器（按需）
├── idempotent/           @Idempotent 写接口防重幂等切面/拦截器（按需）
├── id/                   雪花 ID 与业务单号生成器（按需）
└── mq/                   MqOutbox 本地消息表同事务投递底座（按需）
```

### 1.3 跨模块硬隔离（ArchUnit 强制）
- 模块间**只能依赖对方的 `api` 包**；`api` 包只能依赖自身与 `common`（严禁暴露 `model` 实体或内部实现类）。
- 模块**只能读写归属自己前缀的表**（如 `ord_` 归 `order`），严禁跨模块联表或直写他表。
- 底层基础模块（如 `platform` / `tenant`）不依赖下游业务模块，通过 `api` 定义扩展接口（SPI）由下游反向实现，杜绝循环依赖。

---

## 2. 统一响应、错误码与全局异常处理

- **统一响应信封 `Result<T>`**：所有 HTTP 接口（含过滤器异常与 404）统一输出纯三字段 `{ "code": 0, "data": ..., "msg": "ok" }`（无返回体用 `Result<Void>`）。
- **请求追踪 `X-Request-Id`（走 Header，不进请求体/响应体）**：由 `RequestIdFilter` 读取请求头 `X-Request-Id`（缺省自动生成），写入日志 `MDC`（`requestId`）并原样回写到响应头 `X-Request-Id`（CORS 暴露该响应头），严禁塞入请求 DTO 或 `Result` JSON 体。
- **统一分页 `PageResult<T>`**：分页入参 `XxxPageReqDTO` 继承 `PageReqDTO`（默认 `pageNo = 1`、`pageSize = 20`，上限 `100`）；返回统一为 `Result<PageResult<XxxRspDTO>>`，`PageResult<T>` 固定为 `{ "list": [], "total": 0, "pageNo": 1, "pageSize": 20 }`。
- **错误码分段规范**：6 位整数 `模块(2位) + 类别(1位) + 序号(3位)`（`10` 通用、`11+` 各业务模块；类别位：`0` 参数/请求错误、`1` 鉴权/权限、`2` 业务规则拦截、`3` 资源不存在/状态冲突、`9` 系统异常）。业务代码统一抛 `new BizException(XxxErrorCode.XXX)`，禁止裸抛 `RuntimeException` / `IllegalArgumentException` 表达业务失败。
- **全局异常收敛（`GlobalExceptionHandler` + Filter 异常写回）**：
  - `BizException` → HTTP `200`，返回对应 `code` 与业务 `msg`；
  - 参数与绑定校验异常（`MethodArgumentNotValidException`、`BindException`、`ConstraintViolationException`、`HttpMessageNotReadableException`）→ 提取可读字段提示，返回通用参数错误码（`100xxx`），严禁原样暴露框架异常类名；
  - 未登录 / Token 失效 → HTTP `401` + `Result`；无权限 / 越权 → HTTP `403` + `Result`；路径不存在 → HTTP `404` + `Result`（Security / Filter 链异常同样写回统一 `Result` JSON，禁返回默认 HTML 白页）；
  - 未捕获兜底 `Throwable` → 服务端打印带 `requestId` 的完整 `error` 堆栈，HTTP `500` 对外只返回脱敏提示（如“系统繁忙，请稍后再试”），**严禁把异常堆栈、SQL 语句、库表结构泄露到 `msg` 或 `data`**。

---

## 3. 分层职责、命名与类型细节

- **Controller**：按端/域命名（如 `PlatformPlanController`、`MerchantOrderController`），只做 `@Valid` 校验 → 调 `Service` 接口 → 包装 `Result`。**严禁直接注入 `Mapper`；公共方法签名严禁出现 `model` 实体**。
- **单类单文件**：**一个类一个文件**，严禁把多个 DTO 写成一个文件里的嵌套 `record`；统一使用 Lombok（`@Data` 等）免手写样板代码；转换集中在 `XxxConvert`，不在 Service/Controller 散落 `set`。
- **核心类型铁律**：主键与关联 ID 用雪花 `Long`（JSON 自动序列化为 `String`）；金额一律用 `Long`（单位：**整数分**，以 `Amount` / `Price` 结尾）；时间统一 `DATETIME(3)` 并显式固定时区。
- **多环境配置**：拆分为 `application.yml` + `application-dev.yml` + `application-prod.yml`（测试 `application-test.yml`）；敏感密钥一律通过 `${ENV_NAME:}` 从环境变量读取，无默认硬编码密钥。

---

## 4. MyBatis、数据库迁移与并发一致性

- **SQL 归口 Mapper XML**：仅按主键的单表 `insert` / `selectById` / `updateById` / `deleteById` 可用 `BaseMapper` 内置方法；**一切条件查询、多表查询、批量操作、条件更新一律写在 `resources/mapper/<module>/XxxMapper.xml`**。
- **静态红线（`guard.sh` + ArchUnit 强制）**：
  - 生产代码**严禁使用 `Wrappers` / `LambdaQueryWrapper` / `LambdaUpdateWrapper` / `QueryWrapper` 拼查询条件**；
  - 严禁使用 `@Select` / `@Update` / `@Insert` / `@Delete` 注解写 SQL；业务模块禁止用 `JdbcClient` / `JdbcTemplate` 绕过检查；
  - Mapper XML **严禁 `SELECT *`**，必须定义并引用 `BaseResultMap` 与 `BaseColumnList`。
- **迁移与多租户隔离**：Flyway 脚本按时间戳命名 `V<yyyyMMddHHmm>__<module>_<desc>.sql`，**已合并脚本严禁修改**；不建物理外键；多租户表由拦截器自动注入租户条件（联合索引以租户列打头，严禁手写条件或信任前端传参，无上下文访问租户表必须报错）。
- **并发与异步消息（Outbox）**：扣减与状态流转靠数据库原子条件更新（`WHERE available >= ?`、`WHERE status = ?`）或 `@Version` 乐观锁，严禁“先查再改”；`REPEATABLE READ` 下 CAS 未命中核验或唯一键冲突重试必须走**当前读（`FOR UPDATE` + `flushCache="true"`）**防旧快照误判；发异步消息同事务写本地消息表（Outbox），消费端强制幂等。

---

## 5. 测试规范（日常纯本地秒级轻测为主力）

默认 `./mvnw test`（含本地 `./scripts/guard.sh` 与线上每次 PR CI）**零 Docker、不启 Spring 容器**，直接运行以下纯本地秒级三件套：

1. **Spock 数据驱动单测（主力，`src/test/groovy/**/*Spec.groovy`）**：
   - 直接实例化被测 `ServiceImpl` / `Convert` / 策略类，使用 Spock 原生 `Mock()` / `Stub()` 隔离 `Mapper` 与跨模块 `XxxApi`，毫秒级启动。
   - 用 `given-when-then-where` 数据表穷举正常路径、空值/极值、金额分摊尾差、非法状态机流转、跨租户/角色越权与重复调用幂等分支，强校验具体返回值及关键交互次数与入参。
2. **Mapper XML 离线静态解析单测（零数据库校验持久层）**：
   - 使用 MyBatis `XMLMapperBuilder`（配合 SQL 解析器）在纯内存中加载解析全部 `resources/mapper/**/*.xml`，静态拦截标签错误、`BaseResultMap` / `BaseColumnList` 缺失或拼错、字段映射不一致、SQL 语法错误及 `SELECT *`。
3. **ArchUnit 架构静态单测**：
   - 字节码级校验分层调用边界、跨模块仅调 `api`、表前缀归属、禁 `Wrappers` / SQL 注解与类命名规范。

> **容器集成测试（`@Tag("integration")`，按需可选）**：默认 `test` 阶段排除 `integration` 标签以保证秒级反馈；仅在改动数据库迁移、多租户 SQL 改写插件或真实行锁竞争且需要实库验证时，按需在本地通过 `./mvnw verify` 执行。
