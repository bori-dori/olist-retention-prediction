/*
===============================================================================
File: 08_executive_kpi_dashboard.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Build a reusable analytics presentation layer for executive reporting.

Objects created:
    analytics.vw_order_financials
    analytics.vw_customer_value
    analytics.vw_customer_retention
    analytics.vw_monthly_executive_kpis
    analytics.vw_product_category_performance
    analytics.vw_executive_kpi_summary

Financial definitions:
    Product GMV:
        SUM(order_items.price)

    Freight value:
        SUM(order_items.freight_value)

    Total order value:
        Product GMV + freight value

    Payment value:
        SUM(order_payments.payment_value)

Executive KPI population:
    Delivered orders

Customer identity:
    customer_unique_id

Important:
    - Raw dbo source tables are not modified.
    - Order items and payments are aggregated separately before joining.
    - Views provide reusable presentation-layer outputs.
===============================================================================
*/

USE OlistDB;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO


/*=============================================================================
1. Create Analytics Schema
=============================================================================*/

IF NOT EXISTS
(
    SELECT
        1
    FROM sys.schemas
    WHERE
        name = 'analytics'
)
BEGIN
    EXEC
    (
        'CREATE SCHEMA analytics AUTHORIZATION dbo;'
    );
END;
GO


/*=============================================================================
2. Order-Level Financial View

Grain:
    One row per delivered order

Purpose:
    Provide a reusable order-level financial base without item-payment
    multiplication.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_order_financials
AS

WITH items_by_order AS
(
    SELECT
        oi.order_id,

        COUNT_BIG(*) AS item_row_count,

        COUNT(DISTINCT oi.product_id)
            AS distinct_products,

        COUNT(DISTINCT oi.seller_id)
            AS distinct_sellers,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
        ) AS product_gmv,

        SUM
        (
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS freight_value,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
            +
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS total_order_value

    FROM dbo.olist_order_items_dataset AS oi

    GROUP BY
        oi.order_id
),

payments_by_order AS
(
    SELECT
        p.order_id,

        COUNT_BIG(*) AS payment_record_count,

        COUNT(DISTINCT p.payment_type)
            AS distinct_payment_types,

        MAX(p.payment_installments)
            AS maximum_installments,

        SUM
        (
            CAST(
                p.payment_value AS DECIMAL(18, 2)
            )
        ) AS payment_value,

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

    FROM dbo.olist_order_payments_dataset AS p

    GROUP BY
        p.order_id
)

SELECT
    o.order_id,
    o.customer_id,
    c.customer_unique_id,
    c.customer_state,
    c.customer_city,
    c.customer_zip_code_prefix,

    o.order_status,
    o.order_purchase_timestamp,
    o.order_approved_at,
    o.order_delivered_carrier_date,
    o.order_delivered_customer_date,
    o.order_estimated_delivery_date,

    CAST(
        o.order_purchase_timestamp AS DATE
    ) AS order_purchase_date,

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

    COALESCE(
        p.payment_record_count,
        0
    ) AS payment_record_count,

    COALESCE(
        p.distinct_payment_types,
        0
    ) AS distinct_payment_types,

    COALESCE(
        p.maximum_installments,
        0
    ) AS maximum_installments,

    p.payment_value,

    COALESCE(
        p.used_credit_card,
        0
    ) AS used_credit_card,

    COALESCE(
        p.used_voucher,
        0
    ) AS used_voucher,

    COALESCE(
        p.used_boleto,
        0
    ) AS used_boleto,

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
                CAST(
                    i.freight_value
                    / i.total_order_value
                    AS DECIMAL(18, 6)
                )
        ELSE NULL
    END AS freight_share_of_total,

    CASE
        WHEN
            o.order_delivered_customer_date IS NOT NULL
            AND o.order_estimated_delivery_date IS NOT NULL
            AND o.order_delivered_customer_date
                > o.order_estimated_delivery_date
            THEN 1
        WHEN
            o.order_delivered_customer_date IS NOT NULL
            AND o.order_estimated_delivery_date IS NOT NULL
            THEN 0
        ELSE NULL
    END AS is_late_delivery,

    CASE
        WHEN
            o.order_delivered_customer_date IS NOT NULL
            AND o.order_purchase_timestamp IS NOT NULL
            AND o.order_delivered_customer_date
                >= o.order_purchase_timestamp
            THEN
                DATEDIFF
                (
                    DAY,
                    o.order_purchase_timestamp,
                    o.order_delivered_customer_date
                )
        ELSE NULL
    END AS delivery_days

FROM dbo.olist_orders_dataset AS o

INNER JOIN dbo.olist_customers_dataset AS c
    ON c.customer_id = o.customer_id

INNER JOIN items_by_order AS i
    ON i.order_id = o.order_id

LEFT JOIN payments_by_order AS p
    ON p.order_id = o.order_id

WHERE
    o.order_status = 'delivered'
    AND c.customer_unique_id IS NOT NULL
    AND o.order_purchase_timestamp IS NOT NULL;
GO


/*=============================================================================
3. Customer-Level Value and Retention View

Grain:
    One row per customer_unique_id

Purpose:
    Combine observed customer value, purchase frequency, recency,
    and 90-day repeat-purchase status.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_customer_value
AS

WITH sequenced_orders AS
(
    SELECT
        f.customer_unique_id,
        f.order_id,
        f.customer_state,
        f.customer_city,
        f.order_purchase_timestamp,
        f.product_gmv,
        f.freight_value,
        f.total_order_value,
        f.payment_value,

        ROW_NUMBER() OVER
        (
            PARTITION BY
                f.customer_unique_id
            ORDER BY
                f.order_purchase_timestamp,
                f.order_id
        ) AS customer_order_number

    FROM analytics.vw_order_financials AS f
),

latest_dataset_purchase AS
(
    SELECT
        MAX(order_purchase_timestamp)
            AS latest_purchase_timestamp

    FROM analytics.vw_order_financials
),

customer_summary AS
(
    SELECT
        s.customer_unique_id,

        MIN(s.order_purchase_timestamp)
            AS first_purchase_timestamp,

        MAX(s.order_purchase_timestamp)
            AS last_purchase_timestamp,

        MAX
        (
            CASE
                WHEN s.customer_order_number = 2
                    THEN s.order_purchase_timestamp
            END
        ) AS second_purchase_timestamp,

        COUNT_BIG(*) AS delivered_order_count,

        COUNT_BIG
        (
            DISTINCT CAST(
                s.order_purchase_timestamp AS DATE
            )
        ) AS active_purchase_days,

        SUM(s.product_gmv)
            AS customer_product_gmv,

        SUM(s.freight_value)
            AS customer_freight_value,

        SUM(s.total_order_value)
            AS customer_total_order_value,

        SUM(s.payment_value)
            AS customer_payment_value,

        AVG(s.total_order_value)
            AS customer_average_order_value,

        MAX
        (
            CASE
                WHEN s.customer_order_number = 1
                    THEN s.customer_state
            END
        ) AS first_order_customer_state,

        MAX
        (
            CASE
                WHEN s.customer_order_number = 1
                    THEN s.customer_city
            END
        ) AS first_order_customer_city

    FROM sequenced_orders AS s

    GROUP BY
        s.customer_unique_id
)

SELECT
    c.customer_unique_id,
    c.first_purchase_timestamp,
    c.last_purchase_timestamp,
    c.second_purchase_timestamp,
    c.delivered_order_count,
    c.active_purchase_days,
    c.customer_product_gmv,
    c.customer_freight_value,
    c.customer_total_order_value,
    c.customer_payment_value,
    c.customer_average_order_value,
    c.first_order_customer_state,
    c.first_order_customer_city,

    DATEDIFF
    (
        DAY,
        c.first_purchase_timestamp,
        c.last_purchase_timestamp
    ) AS customer_lifecycle_days,

    DATEDIFF
    (
        DAY,
        c.first_purchase_timestamp,
        c.second_purchase_timestamp
    ) AS days_to_second_purchase,

    CASE
        WHEN c.delivered_order_count >= 2
            THEN 1
        ELSE 0
    END AS is_repeat_customer,

    CASE
        WHEN
            DATEDIFF
            (
                DAY,
                c.first_purchase_timestamp,
                d.latest_purchase_timestamp
            ) >= 90
            THEN 1
        ELSE 0
    END AS has_complete_90_day_window,

    CASE
        WHEN
            c.second_purchase_timestamp IS NOT NULL
            AND DATEDIFF
            (
                DAY,
                c.first_purchase_timestamp,
                c.second_purchase_timestamp
            ) BETWEEN 0 AND 90
            THEN 1
        ELSE 0
    END AS repeat_purchase_90d,

    DATEDIFF
    (
        DAY,
        CAST(
            c.last_purchase_timestamp AS DATE
        ),
        DATEADD
        (
            DAY,
            1,
            CAST(
                d.latest_purchase_timestamp AS DATE
            )
        )
    ) AS recency_days

FROM customer_summary AS c

CROSS JOIN latest_dataset_purchase AS d;
GO


/*=============================================================================
4. Customer Retention View

Grain:
    One row per customer_unique_id

Purpose:
    Calculate the project-wide 90-day repeat-purchase target using valid
    commercial orders rather than delivered orders only.

Valid commercial order:
    order_status NOT IN ('canceled', 'unavailable')

Important:
    - This view is used for retention KPIs.
    - Financial customer-value metrics remain based on delivered orders.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_customer_retention
AS

WITH valid_customer_orders AS
(
    SELECT
        o.order_id,
        c.customer_unique_id,
        o.order_purchase_timestamp,

        ROW_NUMBER() OVER
        (
            PARTITION BY
                c.customer_unique_id
            ORDER BY
                o.order_purchase_timestamp,
                o.order_id
        ) AS customer_order_number

    FROM dbo.olist_orders_dataset AS o

    INNER JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id

    WHERE
        o.order_status NOT IN
        (
            'canceled',
            'unavailable'
        )
        AND o.order_id IS NOT NULL
        AND c.customer_unique_id IS NOT NULL
        AND o.order_purchase_timestamp IS NOT NULL
),

latest_valid_purchase AS
(
    SELECT
        MAX(order_purchase_timestamp)
            AS latest_valid_purchase_timestamp

    FROM valid_customer_orders
),

customer_order_summary AS
(
    SELECT
        customer_unique_id,

        MIN(order_purchase_timestamp)
            AS first_valid_purchase_timestamp,

        MAX(order_purchase_timestamp)
            AS last_valid_purchase_timestamp,

        MAX
        (
            CASE
                WHEN customer_order_number = 2
                    THEN order_purchase_timestamp
            END
        ) AS second_valid_purchase_timestamp,

        COUNT_BIG(*) AS valid_order_count

    FROM valid_customer_orders

    GROUP BY
        customer_unique_id
)

SELECT
    c.customer_unique_id,
    c.first_valid_purchase_timestamp,
    c.last_valid_purchase_timestamp,
    c.second_valid_purchase_timestamp,
    c.valid_order_count,

    CASE
        WHEN c.valid_order_count >= 2
            THEN 1
        ELSE 0
    END AS is_repeat_customer,

    CASE
        WHEN
            DATEDIFF
            (
                DAY,
                c.first_valid_purchase_timestamp,
                d.latest_valid_purchase_timestamp
            ) >= 90
            THEN 1
        ELSE 0
    END AS has_complete_90_day_window,

    CASE
        WHEN
            c.second_valid_purchase_timestamp IS NOT NULL
            AND DATEDIFF
            (
                DAY,
                c.first_valid_purchase_timestamp,
                c.second_valid_purchase_timestamp
            ) BETWEEN 0 AND 90
            THEN 1
        ELSE 0
    END AS repeat_purchase_90d,

    DATEDIFF
    (
        DAY,
        c.first_valid_purchase_timestamp,
        c.second_valid_purchase_timestamp
    ) AS days_to_second_valid_purchase

FROM customer_order_summary AS c

CROSS JOIN latest_valid_purchase AS d;
GO

/*=============================================================================
5. Monthly Executive KPI View

Grain:
    One row per order month

Purpose:
    Support executive trend reporting, growth analysis, and customer mix.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_monthly_executive_kpis
AS

WITH customer_first_month AS
(
    SELECT
        customer_unique_id,

        MIN(order_month)
            AS first_order_month

    FROM analytics.vw_order_financials

    GROUP BY
        customer_unique_id
),

customer_month_activity AS
(
    SELECT DISTINCT
        f.customer_unique_id,
        f.order_month,
        c.first_order_month

    FROM analytics.vw_order_financials AS f

    INNER JOIN customer_first_month AS c
        ON c.customer_unique_id
            = f.customer_unique_id
),

monthly_customer_counts AS
(
    SELECT
        order_month,

        COUNT_BIG
        (
            DISTINCT customer_unique_id
        ) AS active_customers,

        COUNT_BIG
        (
            DISTINCT CASE
                WHEN order_month = first_order_month
                    THEN customer_unique_id
            END
        ) AS new_customers,

        COUNT_BIG
        (
            DISTINCT CASE
                WHEN order_month > first_order_month
                    THEN customer_unique_id
            END
        ) AS returning_customers

    FROM customer_month_activity

    GROUP BY
        order_month
),

monthly_financials AS
(
    SELECT
        order_month,

        COUNT_BIG(*) AS delivered_orders,

        SUM(product_gmv)
            AS product_gmv,

        SUM(freight_value)
            AS freight_value,

        SUM(total_order_value)
            AS total_order_value,

        SUM(payment_value)
            AS payment_value,

        AVG(total_order_value)
            AS average_order_value,

        AVG
        (
            CAST(
                item_row_count AS DECIMAL(18, 4)
            )
        ) AS average_items_per_order,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_late_delivery = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF
            (
                SUM
                (
                    CASE
                        WHEN is_late_delivery IS NOT NULL
                            THEN 1
                        ELSE 0
                    END
                ),
                0
            )
            AS DECIMAL(10, 2)
        ) AS late_delivery_rate_pct

    FROM analytics.vw_order_financials

    GROUP BY
        order_month
),

monthly_base AS
(
    SELECT
        f.order_month,
        f.delivered_orders,
        c.active_customers,
        c.new_customers,
        c.returning_customers,
        f.product_gmv,
        f.freight_value,
        f.total_order_value,
        f.payment_value,
        f.average_order_value,
        f.average_items_per_order,
        f.late_delivery_rate_pct

    FROM monthly_financials AS f

    INNER JOIN monthly_customer_counts AS c
        ON c.order_month = f.order_month
),

monthly_comparison AS
(
    SELECT
        *,

        LAG(delivered_orders) OVER
        (
            ORDER BY order_month
        ) AS previous_month_orders,

        LAG(active_customers) OVER
        (
            ORDER BY order_month
        ) AS previous_month_customers,

        LAG(product_gmv) OVER
        (
            ORDER BY order_month
        ) AS previous_month_product_gmv,

        LAG(total_order_value) OVER
        (
            ORDER BY order_month
        ) AS previous_month_total_order_value

    FROM monthly_base
)

SELECT
    order_month,
    delivered_orders,
    active_customers,
    new_customers,
    returning_customers,

    CAST
    (
        100.0 * returning_customers
        / NULLIF(active_customers, 0)
        AS DECIMAL(10, 2)
    ) AS returning_customer_share_pct,

    product_gmv,
    freight_value,
    total_order_value,
    payment_value,
    average_order_value,
    average_items_per_order,
    late_delivery_rate_pct,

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
    ) AS customer_growth_pct,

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
            total_order_value
            - previous_month_total_order_value
        )
        / NULLIF(previous_month_total_order_value, 0)
        AS DECIMAL(10, 2)
    ) AS total_order_value_growth_pct

FROM monthly_comparison;
GO


/*=============================================================================
6. Product-Category Performance View

Grain:
    One row per translated product category

Purpose:
    Support product portfolio, merchandising, and category prioritization.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_product_category_performance
AS

WITH category_base AS
(
    SELECT
        COALESCE
        (
            t.product_category_name_english,
            p.product_category_name,
            'unknown'
        ) AS product_category,

        COUNT_BIG(*) AS item_rows,

        COUNT
        (
            DISTINCT oi.order_id
        ) AS delivered_orders,

        COUNT
        (
            DISTINCT c.customer_unique_id
        ) AS customers,

        COUNT
        (
            DISTINCT oi.product_id
        ) AS distinct_products,

        COUNT
        (
            DISTINCT oi.seller_id
        ) AS distinct_sellers,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
        ) AS product_gmv,

        SUM
        (
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS freight_value,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
            +
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS total_order_value

    FROM dbo.olist_order_items_dataset AS oi

    INNER JOIN dbo.olist_orders_dataset AS o
        ON o.order_id = oi.order_id

    INNER JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id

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
    customers,
    distinct_products,
    distinct_sellers,
    product_gmv,
    freight_value,
    total_order_value,

    product_gmv
    / NULLIF(delivered_orders, 0)
        AS average_product_gmv_per_order,

    total_order_value
    / NULLIF(delivered_orders, 0)
        AS average_total_order_value_per_order,

    CAST
    (
        100.0 * product_gmv
        / NULLIF(
            SUM(product_gmv) OVER (),
            0
        )
        AS DECIMAL(10, 2)
    ) AS product_gmv_share_pct,

    DENSE_RANK() OVER
    (
        ORDER BY product_gmv DESC
    ) AS product_gmv_rank

FROM category_base;
GO


/*=============================================================================
7. Executive KPI Summary View

Grain:
    One row per KPI

Purpose:
    Provide a compact summary suitable for dashboards and README reporting.
=============================================================================*/

CREATE OR ALTER VIEW analytics.vw_executive_kpi_summary
AS

WITH customer_value_metrics AS
(
    SELECT
        COUNT_BIG(*) AS delivered_customers,

        AVG(customer_total_order_value)
            AS average_customer_value,

        AVG
        (
            CAST(
                delivered_order_count AS DECIMAL(18, 4)
            )
        ) AS average_delivered_orders_per_customer

    FROM analytics.vw_customer_value
),

customer_retention_metrics AS
(
    SELECT
        COUNT_BIG(*) AS valid_customers,

        SUM(is_repeat_customer)
            AS repeat_customers,

        SUM
        (
            CASE
                WHEN has_complete_90_day_window = 1
                    THEN 1
                ELSE 0
            END
        ) AS eligible_90_day_customers,

        SUM
        (
            CASE
                WHEN has_complete_90_day_window = 1
                    THEN repeat_purchase_90d
                ELSE 0
            END
        ) AS repeat_customers_90d

    FROM analytics.vw_customer_retention
),

order_metrics AS
(
    SELECT
        COUNT_BIG(*) AS delivered_orders,

        SUM(product_gmv)
            AS product_gmv,

        SUM(freight_value)
            AS freight_value,

        SUM(total_order_value)
            AS total_order_value,

        SUM(payment_value)
            AS payment_value,

        AVG(total_order_value)
            AS average_order_value,

        CAST
        (
            100.0 * SUM(freight_value)
            / NULLIF(
                SUM(total_order_value),
                0
            )
            AS DECIMAL(18, 4)
        ) AS freight_share_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_late_delivery = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF
            (
                SUM
                (
                    CASE
                        WHEN is_late_delivery IS NOT NULL
                            THEN 1
                        ELSE 0
                    END
                ),
                0
            )
            AS DECIMAL(18, 4)
        ) AS late_delivery_rate_pct

    FROM analytics.vw_order_financials
),

ranked_customers AS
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

    FROM analytics.vw_customer_value
),

concentration_metrics AS
(
    SELECT
        SUM
        (
            CASE
                WHEN customer_rank
                    <= CEILING(
                        total_customers * 0.20
                    )
                    THEN customer_total_order_value
                ELSE 0
            END
        ) AS top_20_customer_value,

        MAX(total_customer_value)
            AS total_customer_value

    FROM ranked_customers
)

SELECT
    'Delivered orders' AS metric_name,

    CAST(
        o.delivered_orders AS DECIMAL(18, 2)
    ) AS metric_value,

    'orders' AS metric_unit,

    1 AS display_order

FROM order_metrics AS o

UNION ALL

SELECT
    'Delivered customers',
    CAST
    (
        c.delivered_customers
        AS DECIMAL(18, 2)
    ),
    'customers',
    2

FROM customer_value_metrics AS c

UNION ALL

SELECT
    'Product GMV',
    CAST(
        o.product_gmv AS DECIMAL(18, 2)
    ),
    'currency units',
    3

FROM order_metrics AS o

UNION ALL

SELECT
    'Freight value',
    CAST(
        o.freight_value AS DECIMAL(18, 2)
    ),
    'currency units',
    4

FROM order_metrics AS o

UNION ALL

SELECT
    'Total order value',
    CAST(
        o.total_order_value AS DECIMAL(18, 2)
    ),
    'currency units',
    5

FROM order_metrics AS o

UNION ALL

SELECT
    'Average order value',
    CAST(
        o.average_order_value AS DECIMAL(18, 2)
    ),
    'currency units',
    6

FROM order_metrics AS o

UNION ALL

SELECT
    'Average customer value',
    CAST(
        c.average_customer_value AS DECIMAL(18, 2)
    ),
    'currency units',
    7

FROM customer_value_metrics AS c

UNION ALL

SELECT
    'Lifetime repeat customer rate',
    CAST
    (
        100.0 * c.repeat_customers
        / NULLIF(c.valid_customers, 0)
        AS DECIMAL(18, 2)
    ),
    'percent',
    8

FROM customer_retention_metrics AS c

UNION ALL

SELECT
    '90-day repeat purchase rate',
    CAST
    (
        100.0 * c.repeat_customers_90d
        / NULLIF
        (
            c.eligible_90_day_customers,
            0
        )
        AS DECIMAL(18, 2)
    ),
    'percent',
    9

FROM customer_retention_metrics AS c

UNION ALL

SELECT
    'Average delivered orders per customer',
    CAST
    (
        c.average_delivered_orders_per_customer
        AS DECIMAL(18, 2)
    ),
    'orders',
    10

FROM customer_value_metrics AS c

UNION ALL

SELECT
    'Freight share of total value',
    CAST(
        o.freight_share_pct
        AS DECIMAL(18, 2)
    ),
    'percent',
    11

FROM order_metrics AS o

UNION ALL

SELECT
    'Late delivery rate',
    CAST(
        o.late_delivery_rate_pct
        AS DECIMAL(18, 2)
    ),
    'percent',
    12

FROM order_metrics AS o

UNION ALL

SELECT
    'Top 20 percent customer value share',
    CAST
    (
        100.0 * c.top_20_customer_value
        / NULLIF(c.total_customer_value, 0)
        AS DECIMAL(18, 2)
    ),
    'percent',
    13

FROM concentration_metrics AS c;
GO


/*=============================================================================
8. Validate Created Views
=============================================================================*/

SELECT
    s.name AS schema_name,
    v.name AS view_name,
    v.create_date,
    v.modify_date

FROM sys.views AS v

INNER JOIN sys.schemas AS s
    ON s.schema_id = v.schema_id

WHERE
    s.name = 'analytics'

ORDER BY
    v.name;
GO


/*=============================================================================
9. Validate Order Financial View Grain
=============================================================================*/

SELECT
    COUNT_BIG(*) AS view_rows,
    COUNT_BIG(DISTINCT order_id)
        AS unique_orders,

    CASE
        WHEN
            COUNT_BIG(*)
            = COUNT_BIG(DISTINCT order_id)
            THEN 'PASSED'
        ELSE 'FAILED'
    END AS order_grain_validation

FROM analytics.vw_order_financials;
GO


/*=============================================================================
10. Validate Customer View Grain
=============================================================================*/

SELECT
    COUNT_BIG(*) AS view_rows,

    COUNT_BIG
    (
        DISTINCT customer_unique_id
    ) AS unique_customers,

    CASE
        WHEN
            COUNT_BIG(*)
            =
            COUNT_BIG
            (
                DISTINCT customer_unique_id
            )
            THEN 'PASSED'
        ELSE 'FAILED'
    END AS customer_grain_validation

FROM analytics.vw_customer_value;
GO

/*=============================================================================
11. Validate Customer Retention View Grain
=============================================================================*/

SELECT
    COUNT_BIG(*) AS view_rows,

    COUNT_BIG
    (
        DISTINCT customer_unique_id
    ) AS unique_customers,

    CASE
        WHEN
            COUNT_BIG(*)
            =
            COUNT_BIG
            (
                DISTINCT customer_unique_id
            )
            THEN 'PASSED'
        ELSE 'FAILED'
    END AS retention_grain_validation

FROM analytics.vw_customer_retention;
GO


/*=============================================================================
12. Executive KPI Summary
=============================================================================*/

SELECT
    metric_name,
    metric_value,
    metric_unit

FROM analytics.vw_executive_kpi_summary

ORDER BY
    display_order;
GO


/*=============================================================================
13. Monthly Executive Dashboard
=============================================================================*/

SELECT
    order_month,
    delivered_orders,
    active_customers,
    new_customers,
    returning_customers,
    returning_customer_share_pct,
    product_gmv,
    freight_value,
    total_order_value,
    average_order_value,
    late_delivery_rate_pct,
    order_growth_pct,
    customer_growth_pct,
    product_gmv_growth_pct,
    total_order_value_growth_pct

FROM analytics.vw_monthly_executive_kpis

ORDER BY
    order_month;
GO


/*=============================================================================
14. Top Product Categories
=============================================================================*/

SELECT TOP (20)
    product_gmv_rank,
    product_category,
    delivered_orders,
    customers,
    distinct_products,
    distinct_sellers,
    product_gmv,
    freight_value,
    total_order_value,
    average_product_gmv_per_order,
    product_gmv_share_pct

FROM analytics.vw_product_category_performance

ORDER BY
    product_gmv_rank,
    product_category;
GO


/*=============================================================================
15. View Design Summary
=============================================================================*/

SELECT
    'analytics.vw_order_financials' AS view_name,
    'One row per delivered order' AS view_grain,
    'Reusable financial and fulfillment base' AS business_purpose

UNION ALL

SELECT
    'analytics.vw_customer_value',
    'One row per customer_unique_id',
    'Customer value, repeat behavior, and recency'

UNION ALL

SELECT
    'analytics.vw_monthly_executive_kpis',
    'One row per calendar month',
    'Executive financial, growth, and customer trend reporting'

UNION ALL

SELECT
    'analytics.vw_product_category_performance',
    'One row per product category',
    'Category portfolio and commercial performance'

UNION ALL

SELECT
    'analytics.vw_executive_kpi_summary',
    'One row per executive KPI',
    'Compact business performance summary'

UNION ALL

SELECT
    'analytics.vw_customer_retention',
    'One row per customer_unique_id',
    'Valid-order repeat behavior and censoring-aware 90-day retention';
GO


PRINT '08_executive_kpi_dashboard.sql completed successfully.';
GO