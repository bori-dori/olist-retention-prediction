/*
===============================================================================
File: 05_revenue_customer_segmentation.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Analyze delivered-order commercial value, customer lifetime value,
    customer-value concentration, Pareto patterns, revenue segments,
    geography, product categories, payment reconciliation, and monthly trends.

Core financial definitions:
    Product GMV:
        SUM(order_items.price)

    Freight value:
        SUM(order_items.freight_value)

    Total order value:
        Product GMV + Freight value

    Payment value:
        SUM(order_payments.payment_value)

    Realized commercial KPI population:
        order_status = 'delivered'

Customer identity:
    customer_unique_id

Important grain rules:
    - Orders are aggregated to one row per order before being joined.
    - Payments are aggregated to one row per order before being joined.
    - Order items are aggregated to one row per order before payment joins.
    - Category analysis uses order-item grain without joining payments.
    - Raw source tables are not modified.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Remove Existing Temporary Tables
    =========================================================================*/

    IF OBJECT_ID('tempdb..#items_by_order') IS NOT NULL
        DROP TABLE #items_by_order;

    IF OBJECT_ID('tempdb..#payments_by_order') IS NOT NULL
        DROP TABLE #payments_by_order;

    IF OBJECT_ID('tempdb..#revenue_base') IS NOT NULL
        DROP TABLE #revenue_base;

    IF OBJECT_ID('tempdb..#customer_value') IS NOT NULL
        DROP TABLE #customer_value;

    IF OBJECT_ID('tempdb..#customer_segments') IS NOT NULL
        DROP TABLE #customer_segments;


    /*=========================================================================
    2. Display Business Definitions
    =========================================================================*/

    SELECT
        metric_name,
        metric_definition
    FROM
    (
        VALUES
            (
                'Realized commercial order',
                'An order with order_status equal to delivered'
            ),
            (
                'Product GMV',
                'Sum of item price for delivered orders'
            ),
            (
                'Freight value',
                'Sum of freight_value for delivered orders'
            ),
            (
                'Total order value',
                'Product GMV plus freight value'
            ),
            (
                'Payment value',
                'Sum of all payment records associated with an order'
            ),
            (
                'Persistent customer',
                'Customer identity defined using customer_unique_id'
            ),
            (
                'Customer lifetime value proxy',
                'Observed delivered-order total value during the dataset period'
            )
    ) AS definitions
    (
        metric_name,
        metric_definition
    );


    /*=========================================================================
    3. Aggregate Order Items to Order Grain

    Grain:
        One row per order_id

    This prevents item rows from multiplying payment rows in later joins.
    =========================================================================*/

    SELECT
        oi.order_id,
        COUNT_BIG(*) AS item_row_count,
        COUNT(DISTINCT oi.product_id) AS distinct_products,
        COUNT(DISTINCT oi.seller_id) AS distinct_sellers,
        SUM(CAST(oi.price AS DECIMAL(18, 2)))
            AS product_gmv,
        SUM(CAST(oi.freight_value AS DECIMAL(18, 2)))
            AS freight_value,
        SUM
        (
            CAST(oi.price AS DECIMAL(18, 2))
            + CAST(oi.freight_value AS DECIMAL(18, 2))
        ) AS total_order_value
    INTO #items_by_order
    FROM dbo.olist_order_items_dataset AS oi
    GROUP BY
        oi.order_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_items_by_order
    ON #items_by_order
    (
        order_id
    );


    /*=========================================================================
    4. Aggregate Payments to Order Grain

    Grain:
        One row per order_id
    =========================================================================*/

    SELECT
        p.order_id,
        COUNT_BIG(*) AS payment_record_count,
        COUNT(DISTINCT p.payment_type) AS distinct_payment_types,
        MAX(p.payment_installments) AS maximum_installments,
        SUM(CAST(p.payment_value AS DECIMAL(18, 2)))
            AS payment_value,

        MAX
        (
            CASE
                WHEN p.payment_type = 'credit_card'
                    THEN 1
                ELSE 0
            END
        ) AS used_credit_card,

        MAX
        (
            CASE
                WHEN p.payment_type = 'voucher'
                    THEN 1
                ELSE 0
            END
        ) AS used_voucher,

        MAX
        (
            CASE
                WHEN p.payment_type = 'boleto'
                    THEN 1
                ELSE 0
            END
        ) AS used_boleto
    INTO #payments_by_order
    FROM dbo.olist_order_payments_dataset AS p
    GROUP BY
        p.order_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_payments_by_order
    ON #payments_by_order
    (
        order_id
    );


    /*=========================================================================
    5. Build Order-Level Revenue Base

    Grain:
        One row per delivered order

    Delivered orders without item records are excluded because product GMV
    and total order value cannot be calculated for them.
    =========================================================================*/

    SELECT
        o.order_id,
        o.customer_id,
        c.customer_unique_id,
        c.customer_state,
        c.customer_city,
        o.order_purchase_timestamp,
        CAST(o.order_purchase_timestamp AS DATE)
            AS order_purchase_date,

        DATEFROMPARTS
        (
            YEAR(o.order_purchase_timestamp),
            MONTH(o.order_purchase_timestamp),
            1
        ) AS order_month,

        i.item_row_count,
        i.distinct_products,
        i.distinct_sellers,
        i.product_gmv,
        i.freight_value,
        i.total_order_value,

        COALESCE(p.payment_record_count, 0)
            AS payment_record_count,

        COALESCE(p.distinct_payment_types, 0)
            AS distinct_payment_types,

        COALESCE(p.maximum_installments, 0)
            AS maximum_installments,

        p.payment_value,
        COALESCE(p.used_credit_card, 0)
            AS used_credit_card,
        COALESCE(p.used_voucher, 0)
            AS used_voucher,
        COALESCE(p.used_boleto, 0)
            AS used_boleto,

        CASE
            WHEN p.payment_value IS NULL
                THEN NULL
            ELSE
                p.payment_value
                - i.total_order_value
        END AS payment_difference,

        CASE
            WHEN i.total_order_value > 0
                THEN
                    i.freight_value
                    / i.total_order_value
            ELSE NULL
        END AS freight_share_of_total

    INTO #revenue_base
    FROM dbo.olist_orders_dataset AS o
    INNER JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id
    INNER JOIN #items_by_order AS i
        ON i.order_id = o.order_id
    LEFT JOIN #payments_by_order AS p
        ON p.order_id = o.order_id
    WHERE
        o.order_status = 'delivered'
        AND c.customer_unique_id IS NOT NULL
        AND o.order_purchase_timestamp IS NOT NULL;


    CREATE UNIQUE CLUSTERED INDEX
        CX_revenue_base_order
    ON #revenue_base
    (
        order_id
    );


    CREATE INDEX
        IX_revenue_base_customer
    ON #revenue_base
    (
        customer_unique_id,
        order_purchase_timestamp
    );


    CREATE INDEX
        IX_revenue_base_month
    ON #revenue_base
    (
        order_month
    );


    /*=========================================================================
    6. Revenue Base Validation
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS revenue_base_rows,
        COUNT(DISTINCT order_id) AS unique_orders,
        COUNT(DISTINCT customer_unique_id)
            AS unique_customers,
        MIN(order_purchase_timestamp)
            AS earliest_delivered_purchase,
        MAX(order_purchase_timestamp)
            AS latest_delivered_purchase,
        SUM
        (
            CASE
                WHEN payment_value IS NULL
                    THEN 1
                ELSE 0
            END
        ) AS orders_without_payment_records
    FROM #revenue_base;


    SELECT
        COUNT_BIG(*) AS delivered_orders_in_source,
        SUM
        (
            CASE
                WHEN i.order_id IS NULL
                    THEN 1
                ELSE 0
            END
        ) AS delivered_orders_without_items,
        SUM
        (
            CASE
                WHEN p.order_id IS NULL
                    THEN 1
                ELSE 0
            END
        ) AS delivered_orders_without_payments
    FROM dbo.olist_orders_dataset AS o
    LEFT JOIN #items_by_order AS i
        ON i.order_id = o.order_id
    LEFT JOIN #payments_by_order AS p
        ON p.order_id = o.order_id
    WHERE
        o.order_status = 'delivered';


    /*=========================================================================
    7. Revenue Overview
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS delivered_orders,
        COUNT(DISTINCT customer_unique_id)
            AS delivered_customers,

        SUM(product_gmv)
            AS product_gmv,

        SUM(freight_value)
            AS freight_value,

        SUM(total_order_value)
            AS total_order_value,

        SUM(payment_value)
            AS total_payment_value,

        AVG(total_order_value)
            AS average_total_order_value,

        AVG(product_gmv)
            AS average_product_gmv_per_order,

        AVG(freight_value)
            AS average_freight_value_per_order,

        AVG
        (
            CAST(item_row_count AS DECIMAL(18, 4))
        ) AS average_items_per_order,

        CAST
        (
            100.0 * SUM(freight_value)
            / NULLIF(SUM(total_order_value), 0)
            AS DECIMAL(10, 2)
        ) AS freight_share_of_total_pct
    FROM #revenue_base;


    /*=========================================================================
    8. Order-Value Distribution

    Percentiles are calculated over delivered-order total order value.
    =========================================================================*/

    WITH order_value_percentiles AS
    (
        SELECT DISTINCT
            PERCENTILE_CONT(0.25) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS first_quartile_order_value,

            PERCENTILE_CONT(0.50) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS median_order_value,

            PERCENTILE_CONT(0.75) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS third_quartile_order_value,

            PERCENTILE_CONT(0.90) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS ninetieth_percentile_order_value,

            PERCENTILE_CONT(0.95) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS ninety_fifth_percentile_order_value,

            PERCENTILE_CONT(0.99) WITHIN GROUP
            (
                ORDER BY total_order_value
            ) OVER () AS ninety_ninth_percentile_order_value
        FROM #revenue_base
    ),
    order_value_aggregates AS
    (
        SELECT
            COUNT_BIG(*) AS delivered_orders,
            MIN(total_order_value)
                AS minimum_order_value,
            AVG(total_order_value)
                AS average_order_value,
            MAX(total_order_value)
                AS maximum_order_value
        FROM #revenue_base
    )
    SELECT
        a.delivered_orders,
        a.minimum_order_value,
        a.average_order_value,
        a.maximum_order_value,
        p.first_quartile_order_value,
        p.median_order_value,
        p.third_quartile_order_value,
        p.ninetieth_percentile_order_value,
        p.ninety_fifth_percentile_order_value,
        p.ninety_ninth_percentile_order_value
    FROM order_value_aggregates AS a
    CROSS JOIN order_value_percentiles AS p;


    /*=========================================================================
    9. Order-Value Bands
    =========================================================================*/

    WITH order_value_bands AS
    (
        SELECT
            CASE
                WHEN total_order_value < 50
                    THEN 'Under 50'
                WHEN total_order_value < 100
                    THEN '50-99.99'
                WHEN total_order_value < 200
                    THEN '100-199.99'
                WHEN total_order_value < 500
                    THEN '200-499.99'
                WHEN total_order_value < 1000
                    THEN '500-999.99'
                ELSE '1000+'
            END AS order_value_band,

            CASE
                WHEN total_order_value < 50 THEN 1
                WHEN total_order_value < 100 THEN 2
                WHEN total_order_value < 200 THEN 3
                WHEN total_order_value < 500 THEN 4
                WHEN total_order_value < 1000 THEN 5
                ELSE 6
            END AS band_order,

            total_order_value
        FROM #revenue_base
    )
    SELECT
        order_value_band,
        COUNT_BIG(*) AS order_count,
        SUM(total_order_value) AS total_order_value,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS order_share_pct,

        CAST
        (
            100.0 * SUM(total_order_value)
            / SUM(SUM(total_order_value)) OVER ()
            AS DECIMAL(10, 2)
        ) AS value_share_pct
    FROM order_value_bands
    GROUP BY
        order_value_band,
        band_order
    ORDER BY
        band_order;


    /*=========================================================================
    10. Payment Reconciliation

    Payment value and total order value should generally be close, but small
    differences may exist because of source-system behavior and rounding.
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS delivered_orders,
        SUM
        (
            CASE
                WHEN payment_value IS NULL
                    THEN 1
                ELSE 0
            END
        ) AS missing_payment_orders,

        SUM
        (
            CASE
                WHEN ABS(payment_difference) <= 0.01
                    THEN 1
                ELSE 0
            END
        ) AS reconciled_within_one_cent,

        SUM
        (
            CASE
                WHEN ABS(payment_difference) > 0.01
                    THEN 1
                ELSE 0
            END
        ) AS orders_with_payment_difference,

        AVG(ABS(payment_difference))
            AS average_absolute_payment_difference,

        MAX(ABS(payment_difference))
            AS maximum_absolute_payment_difference
    FROM #revenue_base;


    SELECT TOP (20)
        order_id,
        total_order_value,
        payment_value,
        payment_difference,
        payment_record_count,
        distinct_payment_types,
        used_voucher
    FROM #revenue_base
    WHERE
        payment_difference IS NOT NULL
        AND ABS(payment_difference) > 0.01
    ORDER BY
        ABS(payment_difference) DESC;


    /*=========================================================================
    11. Build Customer Lifetime-Value Table

    Grain:
        One row per customer_unique_id

    This is an observed historical value proxy rather than a forward-looking
    lifetime-value estimate.
    =========================================================================*/

    WITH customer_totals AS
    (
        SELECT
            customer_unique_id,
            COUNT_BIG(*) AS delivered_order_count,
            COUNT_BIG
            (
                DISTINCT order_purchase_date
            ) AS active_purchase_days,
            MIN(order_purchase_timestamp)
                AS first_delivered_purchase,
            MAX(order_purchase_timestamp)
                AS last_delivered_purchase,
            MAX(customer_state)
                AS customer_state,
            SUM(product_gmv)
                AS customer_product_gmv,
            SUM(freight_value)
                AS customer_freight_value,
            SUM(total_order_value)
                AS customer_total_order_value,
            SUM(payment_value)
                AS customer_payment_value,
            AVG(total_order_value)
                AS customer_average_order_value
        FROM #revenue_base
        GROUP BY
            customer_unique_id
    )
    SELECT
        customer_unique_id,
        delivered_order_count,
        active_purchase_days,
        first_delivered_purchase,
        last_delivered_purchase,
        customer_state,
        customer_product_gmv,
        customer_freight_value,
        customer_total_order_value,
        customer_payment_value,
        customer_average_order_value,

        DATEDIFF
        (
            DAY,
            first_delivered_purchase,
            last_delivered_purchase
        ) AS customer_lifecycle_days
    INTO #customer_value
    FROM customer_totals;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_value
    ON #customer_value
    (
        customer_unique_id
    );


    /*=========================================================================
    12. Customer-Value Distribution
    =========================================================================*/

    WITH customer_value_percentiles AS
    (
        SELECT DISTINCT
            PERCENTILE_CONT(0.25) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS first_quartile_customer_value,

            PERCENTILE_CONT(0.50) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS median_customer_value,

            PERCENTILE_CONT(0.75) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS third_quartile_customer_value,

            PERCENTILE_CONT(0.90) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS ninetieth_percentile_customer_value,

            PERCENTILE_CONT(0.95) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS ninety_fifth_percentile_customer_value,

            PERCENTILE_CONT(0.99) WITHIN GROUP
            (
                ORDER BY customer_total_order_value
            ) OVER () AS ninety_ninth_percentile_customer_value
        FROM #customer_value
    ),
    customer_value_aggregates AS
    (
        SELECT
            COUNT_BIG(*) AS customers,
            MIN(customer_total_order_value)
                AS minimum_customer_value,
            AVG(customer_total_order_value)
                AS average_customer_value,
            MAX(customer_total_order_value)
                AS maximum_customer_value
        FROM #customer_value
    )
    SELECT
        a.customers,
        a.minimum_customer_value,
        a.average_customer_value,
        a.maximum_customer_value,
        p.first_quartile_customer_value,
        p.median_customer_value,
        p.third_quartile_customer_value,
        p.ninetieth_percentile_customer_value,
        p.ninety_fifth_percentile_customer_value,
        p.ninety_ninth_percentile_customer_value
    FROM customer_value_aggregates AS a
    CROSS JOIN customer_value_percentiles AS p;


    /*=========================================================================
    13. Revenue Concentration and Pareto Analysis

    Customers are ranked by observed delivered-order total value.
    =========================================================================*/

    WITH ranked_customers AS
    (
        SELECT
            customer_unique_id,
            customer_total_order_value,

            ROW_NUMBER() OVER
            (
                ORDER BY
                    customer_total_order_value DESC,
                    customer_unique_id
            ) AS customer_rank,

            COUNT_BIG(*) OVER ()
                AS total_customers,

            SUM(customer_total_order_value) OVER
            (
                ORDER BY
                    customer_total_order_value DESC,
                    customer_unique_id
                ROWS BETWEEN UNBOUNDED PRECEDING
                    AND CURRENT ROW
            ) AS cumulative_customer_value,

            SUM(customer_total_order_value) OVER ()
                AS total_customer_value
        FROM #customer_value
    )
    SELECT
        customer_rank,
        customer_unique_id,
        customer_total_order_value,

        CAST
        (
            100.0 * customer_rank
            / NULLIF(total_customers, 0)
            AS DECIMAL(10, 4)
        ) AS cumulative_customer_share_pct,

        CAST
        (
            100.0 * cumulative_customer_value
            / NULLIF(total_customer_value, 0)
            AS DECIMAL(10, 4)
        ) AS cumulative_value_share_pct
    FROM ranked_customers
    WHERE
        customer_rank <= CEILING(
            total_customers * 0.20
        )
    ORDER BY
        customer_rank;


    /*=========================================================================
    14. Revenue Concentration Summary

    Reports value captured by the top 1%, 5%, 10%, 20%, and 30% of customers.
    =========================================================================*/

    WITH ranked_customers AS
    (
        SELECT
            customer_unique_id,
            customer_total_order_value,

            ROW_NUMBER() OVER
            (
                ORDER BY
                    customer_total_order_value DESC,
                    customer_unique_id
            ) AS customer_rank,

            COUNT_BIG(*) OVER ()
                AS total_customers,

            SUM(customer_total_order_value) OVER ()
                AS total_customer_value
        FROM #customer_value
    )
    SELECT
        customer_group,
        customers_in_group,
        customer_value,

        CAST
        (
            100.0 * customers_in_group
            / NULLIF(total_customers, 0)
            AS DECIMAL(10, 2)
        ) AS customer_share_pct,

        CAST
        (
            100.0 * customer_value
            / NULLIF(total_customer_value, 0)
            AS DECIMAL(10, 2)
        ) AS total_value_share_pct
    FROM
    (
        SELECT
            'Top 1%' AS customer_group,

            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.01)
                        THEN 1
                    ELSE 0
                END
            ) AS customers_in_group,

            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.01)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ) AS customer_value,

            MAX(total_customers)
                AS total_customers,

            MAX(total_customer_value)
                AS total_customer_value,

            1 AS group_order
        FROM ranked_customers

        UNION ALL

        SELECT
            'Top 5%',
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.05)
                        THEN 1
                    ELSE 0
                END
            ),
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.05)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ),
            MAX(total_customers),
            MAX(total_customer_value),
            2
        FROM ranked_customers

        UNION ALL

        SELECT
            'Top 10%',
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.10)
                        THEN 1
                    ELSE 0
                END
            ),
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.10)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ),
            MAX(total_customers),
            MAX(total_customer_value),
            3
        FROM ranked_customers

        UNION ALL

        SELECT
            'Top 20%',
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.20)
                        THEN 1
                    ELSE 0
                END
            ),
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.20)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ),
            MAX(total_customers),
            MAX(total_customer_value),
            4
        FROM ranked_customers

        UNION ALL

        SELECT
            'Top 30%',
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.30)
                        THEN 1
                    ELSE 0
                END
            ),
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.30)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ),
            MAX(total_customers),
            MAX(total_customer_value),
            5
        FROM ranked_customers
    ) AS concentration
    ORDER BY
        group_order;


    /*=========================================================================
    15. Build Cumulative-Value Customer Segments

    Segment definitions:
        VIP:
            Customers contributing the first 50% of observed customer value

        High Value:
            Customers contributing the next 30%, up to 80%

        Mid Value:
            Customers contributing the next 15%, up to 95%

        Low Value:
            Remaining customers

    The share before the current customer is used so that customers crossing
    a boundary remain in the segment that generated that boundary.
    =========================================================================*/

    WITH ranked_customer_value AS
    (
        SELECT
            cv.*,

            SUM(customer_total_order_value) OVER
            (
                ORDER BY
                    customer_total_order_value DESC,
                    customer_unique_id
                ROWS BETWEEN UNBOUNDED PRECEDING
                    AND CURRENT ROW
            ) AS cumulative_customer_value,

            SUM(customer_total_order_value) OVER ()
                AS total_customer_value
        FROM #customer_value AS cv
    ),
    customer_value_shares AS
    (
        SELECT
            *,

            CAST
            (
                cumulative_customer_value
                / NULLIF(total_customer_value, 0)
                AS DECIMAL(18, 8)
            ) AS cumulative_value_share,

            CAST
            (
                (
                    cumulative_customer_value
                    - customer_total_order_value
                )
                / NULLIF(total_customer_value, 0)
                AS DECIMAL(18, 8)
            ) AS value_share_before_customer
        FROM ranked_customer_value
    )
    SELECT
        customer_unique_id,
        delivered_order_count,
        active_purchase_days,
        first_delivered_purchase,
        last_delivered_purchase,
        customer_state,
        customer_product_gmv,
        customer_freight_value,
        customer_total_order_value,
        customer_payment_value,
        customer_average_order_value,
        customer_lifecycle_days,
        cumulative_value_share,

        CASE
            WHEN value_share_before_customer < 0.50
                THEN 'VIP'
            WHEN value_share_before_customer < 0.80
                THEN 'High Value'
            WHEN value_share_before_customer < 0.95
                THEN 'Mid Value'
            ELSE 'Low Value'
        END AS customer_value_segment,

        CASE
            WHEN value_share_before_customer < 0.50 THEN 1
            WHEN value_share_before_customer < 0.80 THEN 2
            WHEN value_share_before_customer < 0.95 THEN 3
            ELSE 4
        END AS segment_order

    INTO #customer_segments
    FROM customer_value_shares;


    CREATE UNIQUE CLUSTERED INDEX
        CX_customer_segments
    ON #customer_segments
    (
        customer_unique_id
    );


    /*=========================================================================
    16. Customer Segment Summary
    =========================================================================*/

    SELECT
        customer_value_segment,
        COUNT_BIG(*) AS customers,

        SUM(delivered_order_count)
            AS delivered_orders,

        SUM(customer_product_gmv)
            AS product_gmv,

        SUM(customer_freight_value)
            AS freight_value,

        SUM(customer_total_order_value)
            AS total_order_value,

        AVG(customer_total_order_value)
            AS average_customer_value,

        AVG(customer_average_order_value)
            AS average_order_value,

        AVG
        (
            CAST(
                delivered_order_count AS DECIMAL(18, 4)
            )
        ) AS average_orders_per_customer,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS customer_share_pct,

        CAST
        (
            100.0 * SUM(customer_total_order_value)
            / SUM(SUM(customer_total_order_value)) OVER ()
            AS DECIMAL(10, 2)
        ) AS total_value_share_pct
    FROM #customer_segments
    GROUP BY
        customer_value_segment,
        segment_order
    ORDER BY
        segment_order;


    /*=========================================================================
    17. Repeat-Customer Behavior by Value Segment
    =========================================================================*/

    SELECT
        customer_value_segment,
        COUNT_BIG(*) AS customers,

        SUM
        (
            CASE
                WHEN delivered_order_count >= 2
                    THEN 1
                ELSE 0
            END
        ) AS repeat_customers,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN delivered_order_count >= 2
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS repeat_customer_rate_pct,

        AVG
        (
            CAST(
                customer_lifecycle_days AS DECIMAL(18, 2)
            )
        ) AS average_customer_lifecycle_days
    FROM #customer_segments
    GROUP BY
        customer_value_segment,
        segment_order
    ORDER BY
        segment_order;


    /*=========================================================================
    18. Revenue by Customer State
    =========================================================================*/

    SELECT
        customer_state,
        COUNT_BIG(*) AS delivered_orders,
        COUNT(DISTINCT customer_unique_id)
            AS customers,

        SUM(product_gmv)
            AS product_gmv,

        SUM(freight_value)
            AS freight_value,

        SUM(total_order_value)
            AS total_order_value,

        AVG(total_order_value)
            AS average_order_value,

        CAST
        (
            100.0 * SUM(total_order_value)
            / SUM(SUM(total_order_value)) OVER ()
            AS DECIMAL(10, 2)
        ) AS total_value_share_pct,

        DENSE_RANK() OVER
        (
            ORDER BY SUM(total_order_value) DESC
        ) AS total_value_rank
    FROM #revenue_base
    GROUP BY
        customer_state
    ORDER BY
        total_value_rank,
        customer_state;


    /*=========================================================================
    19. Product-Category Commercial Performance

    Grain:
        Order-item rows from delivered orders

    Payments are intentionally not joined to avoid multiplying item records.
    =========================================================================*/

    WITH category_performance AS
    (
        SELECT
            COALESCE
            (
                t.product_category_name_english,
                p.product_category_name,
                'unknown'
            ) AS product_category,

            COUNT_BIG(*) AS item_rows,

            COUNT(DISTINCT oi.order_id)
                AS delivered_orders,

            COUNT(DISTINCT o.customer_id)
                AS transactional_customers,

            COUNT(DISTINCT oi.product_id)
                AS distinct_products,

            COUNT(DISTINCT oi.seller_id)
                AS distinct_sellers,

            SUM(CAST(oi.price AS DECIMAL(18, 2)))
                AS product_gmv,

            SUM
            (
                CAST(
                    oi.freight_value AS DECIMAL(18, 2)
                )
            ) AS freight_value,

            SUM
            (
                CAST(oi.price AS DECIMAL(18, 2))
                + CAST(
                    oi.freight_value AS DECIMAL(18, 2)
                )
            ) AS total_order_value
        FROM dbo.olist_order_items_dataset AS oi
        INNER JOIN dbo.olist_orders_dataset AS o
            ON o.order_id = oi.order_id
        LEFT JOIN dbo.olist_products_dataset AS p
            ON p.product_id = oi.product_id
        LEFT JOIN dbo.product_category_name_translation AS t
            ON t.product_category_name
                = p.product_category_name
        WHERE
            o.order_status = 'delivered'
        GROUP BY
            COALESCE
            (
                t.product_category_name_english,
                p.product_category_name,
                'unknown'
            )
    )
    SELECT
        product_category,
        item_rows,
        delivered_orders,
        transactional_customers,
        distinct_products,
        distinct_sellers,
        product_gmv,
        freight_value,
        total_order_value,

        product_gmv
        / NULLIF(delivered_orders, 0)
            AS product_gmv_per_order,

        CAST
        (
            100.0 * product_gmv
            / SUM(product_gmv) OVER ()
            AS DECIMAL(10, 2)
        ) AS product_gmv_share_pct,

        DENSE_RANK() OVER
        (
            ORDER BY product_gmv DESC
        ) AS product_gmv_rank
    FROM category_performance
    ORDER BY
        product_gmv_rank,
        product_category;


    /*=========================================================================
    20. Monthly Revenue Trend
    =========================================================================*/

    WITH monthly_value AS
    (
        SELECT
            order_month,
            COUNT_BIG(*) AS delivered_orders,
            COUNT(DISTINCT customer_unique_id)
                AS active_customers,
            SUM(product_gmv)
                AS product_gmv,
            SUM(freight_value)
                AS freight_value,
            SUM(total_order_value)
                AS total_order_value,
            AVG(total_order_value)
                AS average_order_value
        FROM #revenue_base
        GROUP BY
            order_month
    ),
    monthly_comparison AS
    (
        SELECT
            *,

            LAG(product_gmv) OVER
            (
                ORDER BY order_month
            ) AS previous_month_product_gmv,

            LAG(delivered_orders) OVER
            (
                ORDER BY order_month
            ) AS previous_month_orders,

            LAG(active_customers) OVER
            (
                ORDER BY order_month
            ) AS previous_month_customers
        FROM monthly_value
    )
    SELECT
        order_month,
        delivered_orders,
        active_customers,
        product_gmv,
        freight_value,
        total_order_value,
        average_order_value,

        CAST
        (
            100.0
            * (
                product_gmv
                - previous_month_product_gmv
            )
            / NULLIF(previous_month_product_gmv, 0)
            AS DECIMAL(10, 2)
        ) AS product_gmv_growth_pct,

        CAST
        (
            100.0
            * (
                delivered_orders
                - previous_month_orders
            )
            / NULLIF(previous_month_orders, 0)
            AS DECIMAL(10, 2)
        ) AS order_growth_pct,

        CAST
        (
            100.0
            * (
                active_customers
                - previous_month_customers
            )
            / NULLIF(previous_month_customers, 0)
            AS DECIMAL(10, 2)
        ) AS customer_growth_pct
    FROM monthly_comparison
    ORDER BY
        order_month;


    /*=========================================================================
    21. Executive Revenue KPI Summary
    =========================================================================*/

    WITH concentration AS
    (
        SELECT
            customer_unique_id,
            customer_total_order_value,

            ROW_NUMBER() OVER
            (
                ORDER BY
                    customer_total_order_value DESC,
                    customer_unique_id
            ) AS customer_rank,

            COUNT_BIG(*) OVER ()
                AS total_customers,

            SUM(customer_total_order_value) OVER ()
                AS total_customer_value
        FROM #customer_value
    ),
    concentration_summary AS
    (
        SELECT
            SUM
            (
                CASE
                    WHEN customer_rank
                        <= CEILING(total_customers * 0.20)
                        THEN customer_total_order_value
                    ELSE 0
                END
            ) AS top_20_percent_customer_value,

            MAX(total_customer_value)
                AS total_customer_value
        FROM concentration
    )
    SELECT
        'Delivered orders' AS metric_name,
        CAST(COUNT_BIG(*) AS DECIMAL(18, 2))
            AS metric_value,
        'orders' AS metric_unit
    FROM #revenue_base

    UNION ALL

    SELECT
        'Delivered customers',
        CAST
        (
            COUNT(DISTINCT customer_unique_id)
            AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #revenue_base

    UNION ALL

    SELECT
        'Product GMV',
        CAST
        (
            SUM(product_gmv)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #revenue_base

    UNION ALL

    SELECT
        'Freight value',
        CAST
        (
            SUM(freight_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #revenue_base

    UNION ALL

    SELECT
        'Total order value',
        CAST
        (
            SUM(total_order_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #revenue_base

    UNION ALL

    SELECT
        'Average order value',
        CAST
        (
            AVG(total_order_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #revenue_base

    UNION ALL

    SELECT
        'Average customer value',
        CAST
        (
            AVG(customer_total_order_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #customer_value

    UNION ALL

    SELECT
        'Repeat customer rate',
        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN delivered_order_count >= 2
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(18, 2)
        ),
        'percent'
    FROM #customer_value

    UNION ALL

    SELECT
        'Top 20 percent customer value share',
        CAST
        (
            100.0
            * top_20_percent_customer_value
            / NULLIF(total_customer_value, 0)
            AS DECIMAL(18, 2)
        ),
        'percent'
    FROM concentration_summary;


    /*=========================================================================
    22. Interpretation Guide
    =========================================================================*/

    SELECT
        analysis_topic,
        interpretation_rule
    FROM
    (
        VALUES
            (
                'Product GMV',
                'Represents item price value and is reported separately from freight.'
            ),
            (
                'Total order value',
                'Includes product GMV and freight but should not automatically be interpreted as platform net revenue.'
            ),
            (
                'Payment value',
                'Used as a reconciliation measure rather than as a direct replacement for item-based value.'
            ),
            (
                'Customer value',
                'Represents observed historical delivered-order value, not predicted future lifetime value.'
            ),
            (
                'Pareto concentration',
                'Measures concentration of commercial value and does not imply causality.'
            ),
            (
                'Customer segments',
                'Segments are based on cumulative observed value and may change as new transactions occur.'
            ),
            (
                'Category analysis',
                'Uses item-level product GMV and does not join payment rows, preventing many-to-many duplication.'
            ),
            (
                'Monthly trends',
                'The first and final months may be partial and should not be compared directly with complete months.'
            )
    ) AS interpretation
    (
        analysis_topic,
        interpretation_rule
    );


    /*=========================================================================
    23. Remove Temporary Tables
    =========================================================================*/

    DROP TABLE #customer_segments;
    DROP TABLE #customer_value;
    DROP TABLE #revenue_base;
    DROP TABLE #payments_by_order;
    DROP TABLE #items_by_order;


    PRINT '05_revenue_customer_segmentation.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#customer_segments') IS NOT NULL
        DROP TABLE #customer_segments;

    IF OBJECT_ID('tempdb..#customer_value') IS NOT NULL
        DROP TABLE #customer_value;

    IF OBJECT_ID('tempdb..#revenue_base') IS NOT NULL
        DROP TABLE #revenue_base;

    IF OBJECT_ID('tempdb..#payments_by_order') IS NOT NULL
        DROP TABLE #payments_by_order;

    IF OBJECT_ID('tempdb..#items_by_order') IS NOT NULL
        DROP TABLE #items_by_order;

    PRINT '05_revenue_customer_segmentation.sql failed.';

    THROW;

END CATCH;