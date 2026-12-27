-- The Databricks provider has no resource for SQL functions, so these run once per metastore
-- from the deployment job, before the platform stack. The ABAC policies call them.
CREATE CATALOG IF NOT EXISTS governance COMMENT 'Shared policy functions';
CREATE SCHEMA IF NOT EXISTS governance.policies COMMENT 'Mask and filter functions';

CREATE OR REPLACE FUNCTION governance.policies.mask_string(val STRING)
RETURNS STRING RETURN CASE WHEN val IS NULL THEN NULL ELSE '***MASKED***' END;

CREATE OR REPLACE FUNCTION governance.policies.mask_date(val DATE)
RETURNS DATE RETURN CAST(NULL AS DATE);
