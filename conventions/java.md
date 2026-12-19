# Java 后端编码规范（`conventions/java.md`）

> 对人类与所有 AI 工作者强制生效；能静态检查的规则由 `./scripts/guard.sh` 与 ArchUnit 在提交及 CI 阶段零豁免拦截。

## 1. 模块边界与包分层

- **标准包结构**：`com.<org>.<module>` 下按职责划分为：
  - `api`：对外契约接口 `XxxApi`、`api.dto`（跨模块对象，不放 Controller DTO）、`api.event`、本模块错误码枚举 `XxxErrorCode`。
  - 实现分层：`controller`、`service` / `service.impl`（含 `XxxApiImpl`）、`mapper`、`model`、`dto`、`bo`、`enums`、`convert`、`config`、`job`、`mq`。
  - 用不到的包不建，包名全小写；**彻底禁止使用 `internal` 平铺包**。
- **跨模块硬隔离（ArchUnit 强制）**：
  - 模块之间**只能依赖对方的 `api` 包**；`api` 包只能依赖自身与 `common`（严禁暴露 `model` 实体或内部实现类）。
  - 模块**只能读写归属自己前缀的表**（如 `ord_` 归 `order`），严禁跨模块联表或直写其他模块的表。
  - 底层基础模块（如 `platform` / `tenant`）不依赖下游业务模块，通过 `api` 定义扩展接口（SPI）由下游实现，杜绝循环依赖。

## 2. 分层职责、命名与类型

- **Controller 与统一响应体**：
  - 按端/域命名（如 `PlatformPlanController`、`MerchantOrderController`、`MallCartController`），只做 `@Valid` 参数校验 → 调 `Service` 接口 → 封装返回。**严禁直接注入 `Mapper`；公共方法签名严禁出现 `model` 实体**。
  - **统一响应信封 `Result<T>`**：所有 HTTP 接口（含异常响应）统一返回 `Result<T>`，固定格式 `{ "code": 0, "data": ..., "msg": "ok" }`（`code = 0` 为成功，非 0 为业务错误码；`msg` 为用户可读文案，严禁暴露堆栈或 SQL；无返回体用 `Result<Void>`）。
  - **统一分页 `PageResult<T>`**：分页查询入参 `XxxPageReqDTO` 继承公共 `PageReqDTO`（默认 `pageNo = 1`、`pageSize = 20`，上限 `100`）；返回统一为 `Result<PageResult<XxxRspDTO>>`，`PageResult<T>` 固定包含 `{ "list": [], "total": 0, "pageNo": 1, "pageSize": 20 }`。
- **单类单文件**：
  - 入参 `XxxReqDTO` / `XxxPageReqDTO`、出参 `XxxRspDTO`、内部组装对象 `XxxBO`、转换器 `XxxConvert`（集中静态转换，不在 Service/Controller 散落 `set`）。
  - **一个类一个文件**，严禁把多个 DTO 写成一个文件里的嵌套 `record`；统一使用 Lombok（`@Data` 等）消除手写 getter/setter。
- **核心类型铁律**：
  - 主键与关联 ID 用雪花 `Long`（JSON 序列化自动转 `String` 防前端精度丢失）。
  - 金额一律用 `Long`（单位：**整数分**，字段名以 `Amount` / `Price` 结尾）。
  - 时间统一 `DATETIME(3)` 并显式固定时区；业务错误只抛 `BizException(本模块ErrorCode)`。
- **多环境配置**：拆分为 `application.yml` + `application-dev.yml` + `application-prod.yml`（测试用 `application-test.yml`）；敏感密钥一律通过 `${ENV_NAME:}` 从环境变量注入，严禁在配置或代码中写默认密钥。

## 3. MyBatis、数据库迁移与并发一致性

- **SQL 归口 Mapper XML**：
  - 仅按主键的单表操作（`insert`、`selectById`、`updateById`、`deleteById`）可用 MyBatis-Plus `BaseMapper` 内置方法。
  - **一切条件查询、多表查询、批量操作、带业务条件的更新**一律写在 `resources/mapper/<module>/XxxMapper.xml`。
- **静态红线（`guard.sh` + ArchUnit 强制）**：
  - 生产代码**严禁使用 `Wrappers` / `LambdaQueryWrapper` / `LambdaUpdateWrapper` / `QueryWrapper` 拼查询条件**。
  - 严禁使用 `@Select` / `@Update` / `@Insert` / `@Delete` 注解写 SQL；业务模块禁止用 `JdbcClient` / `JdbcTemplate` 手写 SQL 绕过检查。
  - Mapper XML **严禁 `SELECT *`**，含查询的 XML 必须定义并引用 `BaseResultMap` 与 `Base_Column_List`。
- **迁移与多租户隔离**：
  - Flyway 脚本按时间戳命名 `V<yyyyMMddHHmm>__<module>_<desc>.sql`，**已合并脚本严禁修改，只能新增**；不建物理外键。
  - 多租户业务表必带租户列并作为联合索引**第一列**；由多租户拦截器从认证上下文自动注入过滤，**严禁在 SQL 手写租户条件或信任前端传入的租户 ID**；无租户上下文访问租户表必须报错，严禁为跑通测试把业务表塞进忽略白名单。
- **并发与异步消息（RocketMQ / Outbox）**：
  - 扣减与状态迁移一律靠数据库原子条件更新（`WHERE available >= ?`、`WHERE status = ?`）或 `@Version` 乐观锁，严禁“先查再改”；唯一性靠唯一索引兜底并捕获 `DuplicateKeyException` 转业务错误码。
  - MySQL `REPEATABLE READ` 下，CAS 未命中后的状态核验或唯一键冲突重试必须走**当前读（`FOR UPDATE` + `flushCache="true"`）**，防止读到旧快照或一级缓存误判。
  - 业务发消息一律在业务事务内写本地消息表（Outbox），严禁在事务里裸调 MQ 发送端；消费端必须按业务唯一键幂等，并显式恢复租户上下文。

## 4. 测试规范（日常纯本地秒级轻测为主力）

默认 `./mvnw test`（含本地 `./scripts/guard.sh` 与线上每次 PR CI）**零 Docker、不启 Spring 容器**，直接运行以下纯本地秒级三件套：

1. **Spock 数据驱动单测（主力，`src/test/groovy/**/*Spec.groovy`）**：
   - 直接实例化被测 `ServiceImpl` / `Convert` / 策略类，使用 Spock 原生 `Mock()` / `Stub()` 隔离 `Mapper` 与跨模块 `XxxApi`，毫秒级启动。
   - 用 `given-when-then-where` 数据表穷举正常路径、空值/极值、金额分摊尾差、非法状态机流转、跨租户/角色越权与重复调用幂等分支。
   - 必须断言具体返回值及关键写操作的交互次数与入参（如 `1 * orderMapper.updateStatusCas(_, 'CREATED', 'PAID') >> 1`），严禁只测“不抛异常”。
2. **Mapper XML 离线静态解析单测（零数据库校验持久层）**：
   - 使用 MyBatis `XMLMapperBuilder`（配合 SQL 解析器）在纯内存中加载解析全部 `resources/mapper/**/*.xml`，静态拦截 XML 标签/属性错误、`BaseResultMap` 与 `Base_Column_List` 缺失或引用拼错、实体字段映射不一致、SQL 语法错误及 `SELECT *`。
3. **ArchUnit 架构静态单测**：
   - 字节码级校验分层调用边界、跨模块仅调 `api`、表前缀归属、禁 `Wrappers` / SQL 注解与类命名规范。

> **容器集成测试（`@Tag("integration")`，按需可选）**：默认 `test` 阶段排除 `integration` 标签以保证秒级反馈；仅在改动数据库迁移、多租户 SQL 改写插件或真实行锁竞争且需要实库验证时，按需在本地通过 `./mvnw verify` 执行。
