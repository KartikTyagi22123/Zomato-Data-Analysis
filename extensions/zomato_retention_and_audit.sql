-- Zomato Data Analysis Extension: Data Quality Audit, Retention & Demographics
-- Engine: DuckDB (PostgreSQL-compatible SQL)

-- === 01_data_quality_audit ===
SELECT
            COUNT(*) AS total_raw_orders,
            COUNT(*) FILTER (WHERE TRY_CAST(sales_amount AS DOUBLE) <= 0 OR sales_amount IS NULL) AS invalid_sales_rows,
            COUNT(*) FILTER (WHERE r_id IS NULL) AS missing_restaurant_id_rows,
            COUNT(*) FILTER (WHERE TRIM(REPLACE(CAST(currency AS VARCHAR), CHR(13), '')) != 'INR') AS non_inr_rows,
            MIN(TRY_CAST(order_date AS DATE)) AS earliest_order,
            MAX(TRY_CAST(order_date AS DATE)) AS latest_order
        FROM orders_raw;

-- === 02_monthly_trend ===
WITH clean_orders AS (
            SELECT
                TRY_CAST(order_date AS DATE) AS order_dt,
                TRY_CAST(sales_qty AS DOUBLE) AS sales_qty,
                CASE
                    WHEN UPPER(TRIM(REPLACE(CAST(currency AS VARCHAR), CHR(13), ''))) = 'USD'
                    THEN TRY_CAST(sales_amount AS DOUBLE) * 83.0
                    ELSE TRY_CAST(sales_amount AS DOUBLE)
                END AS clean_amount_inr,
                user_id
            FROM orders_raw
            WHERE TRY_CAST(sales_amount AS DOUBLE) > 0
              AND TRY_CAST(order_date AS DATE) IS NOT NULL
        ),
        monthly AS (
            SELECT
                STRFTIME(DATE_TRUNC('month', order_dt), '%Y-%m-%d') AS order_month,
                COUNT(*) AS total_orders,
                COUNT(DISTINCT user_id) AS active_customers,
                ROUND(SUM(clean_amount_inr), 2) AS total_revenue_inr,
                ROUND(AVG(clean_amount_inr), 2) AS avg_order_value_inr
            FROM clean_orders
            GROUP BY 1
        )
        SELECT
            order_month,
            total_orders,
            active_customers,
            total_revenue_inr,
            avg_order_value_inr,
            ROUND(
                (total_revenue_inr - LAG(total_revenue_inr) OVER (ORDER BY order_month))
                / NULLIF(LAG(total_revenue_inr) OVER (ORDER BY order_month), 0) * 100,
                2
            ) AS mom_revenue_growth_pct
        FROM monthly
        ORDER BY order_month;

-- === 03_customer_retention_segments ===
WITH clean_orders AS (
            SELECT
                user_id,
                TRY_CAST(order_date AS DATE) AS order_dt,
                CASE
                    WHEN UPPER(TRIM(REPLACE(CAST(currency AS VARCHAR), CHR(13), ''))) = 'USD'
                    THEN TRY_CAST(sales_amount AS DOUBLE) * 83.0
                    ELSE TRY_CAST(sales_amount AS DOUBLE)
                END AS clean_amount_inr
            FROM orders_raw
            WHERE TRY_CAST(sales_amount AS DOUBLE) > 0
              AND user_id IS NOT NULL
        ),
        user_stats AS (
            SELECT
                user_id,
                COUNT(*) AS order_count,
                SUM(clean_amount_inr) AS lifetime_spend_inr,
                DATE_DIFF('day', MIN(order_dt), MAX(order_dt)) AS active_span_days
            FROM clean_orders
            GROUP BY user_id
        ),
        segmented AS (
            SELECT
                CASE
                    WHEN order_count = 1 THEN '1. One-Time Buyer (1 order)'
                    WHEN order_count BETWEEN 2 AND 3 THEN '2. Repeat Buyer (2-3 orders)'
                    WHEN order_count BETWEEN 4 AND 6 THEN '3. Regular Buyer (4-6 orders)'
                    ELSE '4. Loyal Buyer (7+ orders)'
                END AS customer_segment,
                order_count,
                lifetime_spend_inr,
                active_span_days
            FROM user_stats
        )
        SELECT
            customer_segment,
            COUNT(*) AS customer_count,
            ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS pct_of_customers,
            SUM(order_count) AS total_orders,
            ROUND(SUM(lifetime_spend_inr), 2) AS total_revenue_inr,
            ROUND(SUM(lifetime_spend_inr) * 100.0 / SUM(SUM(lifetime_spend_inr)) OVER (), 2) AS pct_of_revenue,
            ROUND(AVG(lifetime_spend_inr), 2) AS avg_customer_ltv_inr,
            ROUND(AVG(active_span_days), 1) AS avg_active_span_days
        FROM segmented
        GROUP BY customer_segment
        ORDER BY customer_segment;

-- === 04_city_cuisine_demographics ===
WITH clean_orders AS (
            SELECT
                user_id,
                TRY_CAST(r_id AS BIGINT) AS r_id,
                CASE
                    WHEN UPPER(TRIM(REPLACE(CAST(currency AS VARCHAR), CHR(13), ''))) = 'USD'
                    THEN TRY_CAST(sales_amount AS DOUBLE) * 83.0
                    ELSE TRY_CAST(sales_amount AS DOUBLE)
                END AS clean_amount_inr
            FROM orders_raw
            WHERE TRY_CAST(sales_amount AS DOUBLE) > 0
              AND r_id IS NOT NULL
        )
        SELECT
            COALESCE(NULLIF(TRIM(r.city), ''), 'Unknown') AS city,
            COALESCE(NULLIF(TRIM(SPLIT_PART(r.cuisine, ',', 1)), ''), 'Unknown') AS primary_cuisine,
            COALESCE(u."Occupation", 'Unknown') AS occupation,
            COALESCE(u."Monthly Income", 'Unknown') AS monthly_income,
            COALESCE(u."Gender", 'Unknown') AS gender,
            COUNT(*) AS total_orders,
            COUNT(DISTINCT o.user_id) AS unique_customers,
            ROUND(SUM(o.clean_amount_inr), 2) AS total_revenue_inr,
            ROUND(AVG(o.clean_amount_inr), 2) AS avg_order_value_inr
        FROM clean_orders o
        LEFT JOIN restaurant_raw r ON o.r_id = TRY_CAST(r.id AS BIGINT)
        LEFT JOIN users_raw u ON o.user_id = u.user_id
        GROUP BY 1, 2, 3, 4, 5
        HAVING COUNT(*) >= 5;

