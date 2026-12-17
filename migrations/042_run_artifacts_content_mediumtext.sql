-- Widen legacy artifact storage to accommodate the 1 MiB artifact contract.
-- The Compose startup runs this automatically. Run before starting the new
-- platform in other deployment pipelines. Safe to repeat.
-- 中文说明：
-- 本迁移把旧版 run_artifacts.content 列扩展为 MEDIUMTEXT，以容纳 1 MiB 产物契约。
-- Compose 启动会自动执行；其他部署方式需在启动新平台前手动执行。
-- 本迁移可安全重复执行：没有需要扩展的列时执行空语句，不做任何变更。
SET @loopforge_artifact_ddl = (
  -- 仅当当前库的 run_artifacts.content 为 TEXT 时构造 ALTER 语句，
  -- 并保留原列的字符集、排序规则和可空性。
  SELECT CONCAT(
    'ALTER TABLE `run_artifacts` MODIFY COLUMN `content` MEDIUMTEXT',
    ' CHARACTER SET ', CHARACTER_SET_NAME, ' COLLATE ', COLLATION_NAME,
    IF(IS_NULLABLE = 'YES', ' NULL', ' NOT NULL')
  )
  FROM information_schema.COLUMNS
  -- DATABASE() 表示当前连接的默认数据库。
  WHERE TABLE_SCHEMA = DATABASE()
    AND TABLE_NAME = 'run_artifacts'
    AND COLUMN_NAME = 'content'
    AND DATA_TYPE = 'text'
);
-- 找不到匹配列时用 DO 0 占位，避免 PREPARE 执行空语句。
SET @loopforge_artifact_ddl = COALESCE(@loopforge_artifact_ddl, 'DO 0');
-- 预编译、执行并释放动态语句。
PREPARE loopforge_artifact_stmt FROM @loopforge_artifact_ddl;
EXECUTE loopforge_artifact_stmt;
DEALLOCATE PREPARE loopforge_artifact_stmt;
