/*
===============================================================================
File: 09_product_delivery_review_insights.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Analyze delivery performance, customer reviews, product categories,
    freight burden, order value, and seller performance while preserving
    correct analytical grain.

Prerequisite:
    08_executive_kpi_dashboard.sql must be executed first because this script
    uses analytics.vw_order_financials.

Grain rules:
    - Order financial and delivery base:
        One row per delivered order
    - Review base:
        One row per order_id
    - Category bridge:
        One row per order_id and product category
    - Seller bridge:
        One row per order_id and seller_id

Important:
    - Duplicate source review IDs are not deleted.
    - Multiple review records are aggregated to order grain.
    - Reviews are not joined directly to raw item rows.
    - Findings are descriptive associations, not causal estimates.
    - Raw source tables are not modified.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Validate Required Analytics View
    =========================================================================*/

    IF OBJECT_ID(
        'analytics.vw_order_financials',
        'V'
    ) IS NULL
    BEGIN
        THROW 50009,
            'Required view analytics.vw_order_financials does not exist. Run Part 8 first.',
            1;
    END;


    /*=========================================================================
    2. Remove Existing Temporary Tables
    =========================================================================*/

    IF OBJECT_ID('tempdb..#reviews_by_order') IS NOT NULL
        DROP TABLE #reviews_by_order;

    IF OBJECT_ID('tempdb..#order_experience') IS NOT NULL
        DROP TABLE #order_experience;

    IF OBJECT_ID('tempdb..#order_categories') IS NOT NULL
        DROP TABLE #order_categories;

    IF OBJECT_ID('tempdb..#category_experience') IS NOT NULL
        DROP TABLE #category_experience;

    IF OBJECT_ID('tempdb..#seller_orders') IS NOT NULL
        DROP TABLE #seller_orders;


    /*=========================================================================
    3. Display Business Definitions
    =========================================================================*/

    SELECT
        metric_name,
        metric_definition
    FROM
    (
        VALUES
            (
                'Analysis population',
                'Delivered orders available in analytics.vw_order_financials'
            ),
            (
                'On-time delivery',
                'Customer delivery timestamp is on or before estimated delivery date'
            ),
            (
                'Late delivery',
                'Customer delivery timestamp occurs after estimated delivery date'
            ),
            (
                'Delivery delay days',
                'Days between estimated and actual customer delivery when delivered late'
            ),
            (
                'Review score',
                'Average review score after aggregating source reviews to order grain'
            ),
            (
                'Freight share',
                'Freight value divided by total order value'
            ),
            (
                'Category satisfaction',
                'Average order-level review score for orders containing the category'
            ),
            (
                'Seller performance',
                'Order-level commercial, fulfillment, and review metrics by seller'
            )
    ) AS definitions
    (
        metric_name,
        metric_definition
    );


    /*=========================================================================
    4. Aggregate Reviews to Order Grain

    Grain:
        One row per order_id

    Duplicate review IDs are preserved in the source but aggregated here.
    =========================================================================*/

    SELECT
        r.order_id,

        COUNT_BIG(*) AS review_record_count,

        COUNT
        (
            DISTINCT r.review_id
        ) AS distinct_review_ids,

        AVG
        (
            CAST(
                r.review_score AS DECIMAL(18, 4)
            )
        ) AS average_review_score,

        MIN(r.review_score)
            AS minimum_review_score,

        MAX(r.review_score)
            AS maximum_review_score,

        MAX
        (
            CASE
                WHEN r.review_comment_title IS NOT NULL
                    AND LTRIM(RTRIM(r.review_comment_title)) <> ''
                    THEN 1
                ELSE 0
            END
        ) AS has_review_title,

        MAX
        (
            CASE
                WHEN r.review_comment_message IS NOT NULL
                    AND LTRIM(RTRIM(r.review_comment_message)) <> ''
                    THEN 1
                ELSE 0
            END
        ) AS has_review_message,

        MIN(r.review_creation_date)
            AS first_review_creation_date,

        MAX(r.review_answer_timestamp)
            AS latest_review_answer_timestamp,

        CASE
            WHEN
                MIN(r.review_creation_date) IS NOT NULL
                AND MAX(r.review_answer_timestamp) IS NOT NULL
                AND MAX(r.review_answer_timestamp)
                    >= MIN(r.review_creation_date)
                THEN
                    DATEDIFF
                    (
                        HOUR,
                        MIN(r.review_creation_date),
                        MAX(r.review_answer_timestamp)
                    )
            ELSE NULL
        END AS review_response_hours

    INTO #reviews_by_order
    FROM dbo.olist_order_reviews_dataset AS r
    WHERE
        r.order_id IS NOT NULL
    GROUP BY
        r.order_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_reviews_by_order
    ON #reviews_by_order
    (
        order_id
    );


    /*=========================================================================
    5. Build Order-Level Customer Experience Base

    Grain:
        One row per delivered order
    =========================================================================*/

    SELECT
        f.order_id,
        f.customer_unique_id,
        f.customer_state,
        f.customer_city,
        f.order_purchase_timestamp,
        f.order_purchase_date,
        f.order_month,

        f.item_row_count,
        f.distinct_products,
        f.distinct_sellers,

        f.product_gmv,
        f.freight_value,
        f.total_order_value,
        f.payment_value,
        f.payment_difference,
        f.freight_share_of_total,

        f.order_approved_at,
        f.order_delivered_carrier_date,
        f.order_delivered_customer_date,
        f.order_estimated_delivery_date,

        f.delivery_days,
        f.is_late_delivery,

        CASE
            WHEN
                f.order_delivered_customer_date IS NOT NULL
                AND f.order_estimated_delivery_date IS NOT NULL
                THEN
                    DATEDIFF
                    (
                        DAY,
                        f.order_estimated_delivery_date,
                        f.order_delivered_customer_date
                    )
            ELSE NULL
        END AS delivery_variance_days,

        CASE
            WHEN
                f.order_delivered_customer_date IS NOT NULL
                AND f.order_estimated_delivery_date IS NOT NULL
                AND f.order_delivered_customer_date
                    > f.order_estimated_delivery_date
                THEN
                    DATEDIFF
                    (
                        DAY,
                        f.order_estimated_delivery_date,
                        f.order_delivered_customer_date
                    )
            ELSE 0
        END AS delivery_delay_days,

        CASE
            WHEN
                f.order_delivered_customer_date IS NOT NULL
                AND f.order_estimated_delivery_date IS NOT NULL
                AND f.order_delivered_customer_date
                    < f.order_estimated_delivery_date
                THEN
                    DATEDIFF
                    (
                        DAY,
                        f.order_delivered_customer_date,
                        f.order_estimated_delivery_date
                    )
            ELSE 0
        END AS days_delivered_early,

        r.review_record_count,
        r.distinct_review_ids,
        r.average_review_score,
        r.minimum_review_score,
        r.maximum_review_score,
        r.has_review_title,
        r.has_review_message,
        r.first_review_creation_date,
        r.latest_review_answer_timestamp,
        r.review_response_hours,

        CASE
            WHEN r.order_id IS NOT NULL
                THEN 1
            ELSE 0
        END AS has_review,

        CASE
            WHEN r.average_review_score >= 4
                THEN 1
            WHEN r.average_review_score IS NOT NULL
                THEN 0
            ELSE NULL
        END AS is_positive_review,

        CASE
            WHEN r.average_review_score <= 2
                THEN 1
            WHEN r.average_review_score IS NOT NULL
                THEN 0
            ELSE NULL
        END AS is_negative_review

    INTO #order_experience
    FROM analytics.vw_order_financials AS f
    LEFT JOIN #reviews_by_order AS r
        ON r.order_id = f.order_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_order_experience
    ON #order_experience
    (
        order_id
    );


    CREATE INDEX
        IX_order_experience_delivery_review
    ON #order_experience
    (
        is_late_delivery,
        average_review_score
    );


    CREATE INDEX
        IX_order_experience_month
    ON #order_experience
    (
        order_month
    );


    /*=========================================================================
    6. Validate Analytical Grain and Review Coverage
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS order_experience_rows,

        COUNT_BIG
        (
            DISTINCT order_id
        ) AS unique_orders,

        CASE
            WHEN
                COUNT_BIG(*)
                = COUNT_BIG(DISTINCT order_id)
                THEN 'PASSED'
            ELSE 'FAILED'
        END AS order_grain_validation,

        SUM(has_review)
            AS orders_with_review,

        COUNT_BIG(*) - SUM(has_review)
            AS orders_without_review,

        CAST
        (
            100.0 * SUM(has_review)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS review_coverage_pct

    FROM #order_experience;


    SELECT
        COUNT_BIG(*) AS review_order_rows,

        SUM
        (
            CASE
                WHEN review_record_count > 1
                    THEN 1
                ELSE 0
            END
        ) AS orders_with_multiple_review_records,

        MAX(review_record_count)
            AS maximum_review_records_per_order,

        AVG
        (
            CAST(
                review_record_count AS DECIMAL(18, 4)
            )
        ) AS average_review_records_per_reviewed_order

    FROM #reviews_by_order;


    /*=========================================================================
    7. Executive Delivery and Review Overview
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS delivered_orders,

        SUM
        (
            CASE
                WHEN is_late_delivery IS NOT NULL
                    THEN 1
                ELSE 0
            END
        ) AS orders_with_delivery_evaluation,

        SUM
        (
            CASE
                WHEN is_late_delivery = 1
                    THEN 1
                ELSE 0
            END
        ) AS late_orders,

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
        ) AS late_delivery_rate_pct,

        AVG
        (
            CAST(
                delivery_days AS DECIMAL(18, 2)
            )
        ) AS average_delivery_days,

        AVG
        (
            CAST(
                delivery_variance_days AS DECIMAL(18, 2)
            )
        ) AS average_delivery_variance_days,

        SUM(has_review)
            AS reviewed_orders,

        AVG(average_review_score)
            AS average_review_score,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_positive_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS positive_review_rate_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct

    FROM #order_experience;


    /*=========================================================================
    8. On-Time versus Late Delivery Performance
    =========================================================================*/

    SELECT
        CASE
            WHEN is_late_delivery = 0
                THEN 'On time or early'
            WHEN is_late_delivery = 1
                THEN 'Late'
            ELSE 'Delivery date unavailable'
        END AS delivery_status,

        COUNT_BIG(*) AS orders,

        AVG
        (
            CAST(
                delivery_days AS DECIMAL(18, 2)
            )
        ) AS average_delivery_days,

        AVG
        (
            CAST(
                delivery_delay_days AS DECIMAL(18, 2)
            )
        ) AS average_delay_days,

        AVG(average_review_score)
            AS average_review_score,

        SUM(has_review)
            AS reviewed_orders,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_positive_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS positive_review_rate_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct,

        AVG(total_order_value)
            AS average_total_order_value

    FROM #order_experience
    GROUP BY
        CASE
            WHEN is_late_delivery = 0
                THEN 'On time or early'
            WHEN is_late_delivery = 1
                THEN 'Late'
            ELSE 'Delivery date unavailable'
        END
    ORDER BY
        CASE
            WHEN
                CASE
                    WHEN is_late_delivery = 0
                        THEN 'On time or early'
                    WHEN is_late_delivery = 1
                        THEN 'Late'
                    ELSE 'Delivery date unavailable'
                END = 'On time or early'
                THEN 1
            WHEN
                CASE
                    WHEN is_late_delivery = 0
                        THEN 'On time or early'
                    WHEN is_late_delivery = 1
                        THEN 'Late'
                    ELSE 'Delivery date unavailable'
                END = 'Late'
                THEN 2
            ELSE 3
        END;


    /*=========================================================================
    9. Delivery-Timing Bands and Review Outcomes
    =========================================================================*/

    WITH delivery_bands AS
    (
        SELECT
            *,

            CASE
                WHEN is_late_delivery IS NULL
                    THEN 'Unavailable'
                WHEN delivery_variance_days <= -8
                    THEN '8+ days early'
                WHEN delivery_variance_days BETWEEN -7 AND -1
                    THEN '1-7 days early'
                WHEN delivery_variance_days = 0
                    THEN 'On estimated date'
                WHEN delivery_variance_days BETWEEN 1 AND 3
                    THEN '1-3 days late'
                WHEN delivery_variance_days BETWEEN 4 AND 7
                    THEN '4-7 days late'
                ELSE '8+ days late'
            END AS delivery_timing_band,

            CASE
                WHEN is_late_delivery IS NULL THEN 7
                WHEN delivery_variance_days <= -8 THEN 1
                WHEN delivery_variance_days BETWEEN -7 AND -1 THEN 2
                WHEN delivery_variance_days = 0 THEN 3
                WHEN delivery_variance_days BETWEEN 1 AND 3 THEN 4
                WHEN delivery_variance_days BETWEEN 4 AND 7 THEN 5
                ELSE 6
            END AS timing_order

        FROM #order_experience
    )
    SELECT
        delivery_timing_band,

        COUNT_BIG(*) AS orders,

        AVG
        (
            CAST(
                delivery_days AS DECIMAL(18, 2)
            )
        ) AS average_delivery_days,

        AVG(average_review_score)
            AS average_review_score,

        SUM(has_review)
            AS reviewed_orders,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct

    FROM delivery_bands
    GROUP BY
        delivery_timing_band,
        timing_order
    ORDER BY
        timing_order;


    /*=========================================================================
    10. Review Score Distribution
    =========================================================================*/

    WITH rounded_review_scores AS
    (
        SELECT
            CAST
            (
                ROUND(
                    average_review_score,
                    0
                ) AS INT
            ) AS review_score
        FROM #order_experience
        WHERE
            average_review_score IS NOT NULL
    )
    SELECT
        review_score,
        COUNT_BIG(*) AS reviewed_orders,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS reviewed_order_share_pct

    FROM rounded_review_scores
    GROUP BY
        review_score
    ORDER BY
        review_score;


    /*=========================================================================
    11. Review Content and Response Profile
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS reviewed_orders,

        SUM(has_review_title)
            AS orders_with_review_title,

        SUM(has_review_message)
            AS orders_with_review_message,

        CAST
        (
            100.0 * SUM(has_review_title)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS review_title_rate_pct,

        CAST
        (
            100.0 * SUM(has_review_message)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS review_message_rate_pct,

        AVG
        (
            CAST(
                review_response_hours AS DECIMAL(18, 2)
            )
        ) AS average_review_response_hours,

        MIN(review_response_hours)
            AS minimum_review_response_hours,

        MAX(review_response_hours)
            AS maximum_review_response_hours

    FROM #order_experience
    WHERE
        has_review = 1;


    /*=========================================================================
    12. Freight Burden and Review Outcomes
    =========================================================================*/

    WITH freight_bands AS
    (
        SELECT
            *,

            CASE
                WHEN freight_share_of_total IS NULL
                    THEN 'Unavailable'
                WHEN freight_share_of_total < 0.10
                    THEN 'Under 10%'
                WHEN freight_share_of_total < 0.20
                    THEN '10-19.99%'
                WHEN freight_share_of_total < 0.30
                    THEN '20-29.99%'
                WHEN freight_share_of_total < 0.40
                    THEN '30-39.99%'
                ELSE '40%+'
            END AS freight_share_band,

            CASE
                WHEN freight_share_of_total IS NULL THEN 6
                WHEN freight_share_of_total < 0.10 THEN 1
                WHEN freight_share_of_total < 0.20 THEN 2
                WHEN freight_share_of_total < 0.30 THEN 3
                WHEN freight_share_of_total < 0.40 THEN 4
                ELSE 5
            END AS band_order

        FROM #order_experience
    )
    SELECT
        freight_share_band,

        COUNT_BIG(*) AS orders,

        AVG(freight_value)
            AS average_freight_value,

        AVG(total_order_value)
            AS average_total_order_value,

        AVG
        (
            CAST(
                freight_share_of_total AS DECIMAL(18, 6)
            )
        ) AS average_freight_share,

        AVG(average_review_score)
            AS average_review_score,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct

    FROM freight_bands
    GROUP BY
        freight_share_band,
        band_order
    ORDER BY
        band_order;


    /*=========================================================================
    13. Order-Value Bands and Review Outcomes
    =========================================================================*/

    WITH order_value_bands AS
    (
        SELECT
            *,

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
            END AS band_order

        FROM #order_experience
    )
    SELECT
        order_value_band,

        COUNT_BIG(*) AS orders,

        AVG(total_order_value)
            AS average_total_order_value,

        AVG(delivery_days)
            AS average_delivery_days,

        AVG(average_review_score)
            AS average_review_score,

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
        ) AS late_delivery_rate_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct

    FROM order_value_bands
    GROUP BY
        order_value_band,
        band_order
    ORDER BY
        band_order;


    /*=========================================================================
    14. Build Order-Category Bridge

    Grain:
        One row per order_id and product category

    Multiple item rows in the same order and category are aggregated.
    =========================================================================*/

    SELECT
        oi.order_id,

        COALESCE
        (
            t.product_category_name_english,
            p.product_category_name,
            'unknown'
        ) AS product_category,

        COUNT_BIG(*) AS category_item_rows,

        COUNT
        (
            DISTINCT oi.product_id
        ) AS category_distinct_products,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
        ) AS category_product_gmv,

        SUM
        (
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS category_freight_value

    INTO #order_categories
    FROM dbo.olist_order_items_dataset AS oi
    INNER JOIN analytics.vw_order_financials AS f
        ON f.order_id = oi.order_id
    LEFT JOIN dbo.olist_products_dataset AS p
        ON p.product_id = oi.product_id
    LEFT JOIN dbo.product_category_name_translation AS t
        ON t.product_category_name
            = p.product_category_name
    GROUP BY
        oi.order_id,
        COALESCE
        (
            t.product_category_name_english,
            p.product_category_name,
            'unknown'
        );


    CREATE UNIQUE CLUSTERED INDEX
        CX_order_categories
    ON #order_categories
    (
        order_id,
        product_category
    );


    /*=========================================================================
    15. Build Category Customer-Experience Base
    =========================================================================*/

    SELECT
        oc.order_id,
        oc.product_category,
        oc.category_item_rows,
        oc.category_distinct_products,
        oc.category_product_gmv,
        oc.category_freight_value,

        oe.customer_unique_id,
        oe.total_order_value,
        oe.delivery_days,
        oe.is_late_delivery,
        oe.delivery_delay_days,
        oe.has_review,
        oe.average_review_score,
        oe.is_positive_review,
        oe.is_negative_review

    INTO #category_experience
    FROM #order_categories AS oc
    INNER JOIN #order_experience AS oe
        ON oe.order_id = oc.order_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_category_experience
    ON #category_experience
    (
        order_id,
        product_category
    );


    /*=========================================================================
    16. Product-Category Experience Performance

    Review score is counted once per order-category combination rather than
    once per raw item row.
    =========================================================================*/

    SELECT
        product_category,

        COUNT_BIG(*) AS category_order_rows,

        COUNT
        (
            DISTINCT order_id
        ) AS delivered_orders,

        COUNT
        (
            DISTINCT customer_unique_id
        ) AS customers,

        SUM(category_item_rows)
            AS item_rows,

        SUM(category_product_gmv)
            AS product_gmv,

        SUM(category_freight_value)
            AS freight_value,

        AVG(average_review_score)
            AS average_review_score,

        SUM(has_review)
            AS reviewed_order_rows,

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
        ) AS late_delivery_rate_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct,

        DENSE_RANK() OVER
        (
            ORDER BY SUM(category_product_gmv) DESC
        ) AS product_gmv_rank

    FROM #category_experience
    GROUP BY
        product_category
    HAVING
        COUNT(DISTINCT order_id) >= 100
    ORDER BY
        product_gmv_rank,
        product_category;


    /*=========================================================================
    17. High-Volume Categories with Experience Risk
    =========================================================================*/

    WITH category_summary AS
    (
        SELECT
            product_category,

            COUNT
            (
                DISTINCT order_id
            ) AS delivered_orders,

            SUM(category_product_gmv)
                AS product_gmv,

            AVG(average_review_score)
                AS average_review_score,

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
            ) AS late_delivery_rate_pct,

            CAST
            (
                100.0
                * SUM
                (
                    CASE
                        WHEN is_negative_review = 1
                            THEN 1
                        ELSE 0
                    END
                )
                / NULLIF(SUM(has_review), 0)
                AS DECIMAL(10, 2)
            ) AS negative_review_rate_pct

        FROM #category_experience
        GROUP BY
            product_category
        HAVING
            COUNT(DISTINCT order_id) >= 100
    )
    SELECT TOP (20)
        product_category,
        delivered_orders,
        product_gmv,
        average_review_score,
        late_delivery_rate_pct,
        negative_review_rate_pct

    FROM category_summary
    ORDER BY
        product_gmv DESC,
        negative_review_rate_pct DESC;


    /*=========================================================================
    18. Build Seller-Order Bridge

    Grain:
        One row per order_id and seller_id
    =========================================================================*/

    SELECT
        oi.order_id,
        oi.seller_id,

        COUNT_BIG(*) AS seller_item_rows,

        COUNT
        (
            DISTINCT oi.product_id
        ) AS seller_distinct_products,

        SUM
        (
            CAST(
                oi.price AS DECIMAL(18, 2)
            )
        ) AS seller_product_gmv,

        SUM
        (
            CAST(
                oi.freight_value AS DECIMAL(18, 2)
            )
        ) AS seller_freight_value

    INTO #seller_orders
    FROM dbo.olist_order_items_dataset AS oi
    INNER JOIN analytics.vw_order_financials AS f
        ON f.order_id = oi.order_id
    GROUP BY
        oi.order_id,
        oi.seller_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_seller_orders
    ON #seller_orders
    (
        order_id,
        seller_id
    );


    /*=========================================================================
    19. Seller Commercial and Experience Performance

    Only sellers with at least 100 delivered orders are displayed.
    =========================================================================*/

    SELECT
        so.seller_id,
        s.seller_state,
        s.seller_city,

        COUNT_BIG(*) AS seller_order_rows,

        COUNT
        (
            DISTINCT so.order_id
        ) AS delivered_orders,

        SUM(so.seller_item_rows)
            AS item_rows,

        SUM(so.seller_product_gmv)
            AS product_gmv,

        SUM(so.seller_freight_value)
            AS freight_value,

        AVG(oe.average_review_score)
            AS average_review_score,

        AVG
        (
            CAST(
                oe.delivery_days AS DECIMAL(18, 2)
            )
        ) AS average_delivery_days,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN oe.is_late_delivery = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF
            (
                SUM
                (
                    CASE
                        WHEN oe.is_late_delivery IS NOT NULL
                            THEN 1
                        ELSE 0
                    END
                ),
                0
            )
            AS DECIMAL(10, 2)
        ) AS late_delivery_rate_pct,

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN oe.is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(oe.has_review), 0)
            AS DECIMAL(10, 2)
        ) AS negative_review_rate_pct,

        DENSE_RANK() OVER
        (
            ORDER BY SUM(so.seller_product_gmv) DESC
        ) AS product_gmv_rank

    FROM #seller_orders AS so
    INNER JOIN #order_experience AS oe
        ON oe.order_id = so.order_id
    LEFT JOIN dbo.olist_sellers_dataset AS s
        ON s.seller_id = so.seller_id
    GROUP BY
        so.seller_id,
        s.seller_state,
        s.seller_city
    HAVING
        COUNT(DISTINCT so.order_id) >= 100
    ORDER BY
        product_gmv_rank,
        so.seller_id;


    /*=========================================================================
    20. Monthly Delivery and Review Trend
    =========================================================================*/

    WITH monthly_experience AS
    (
        SELECT
            order_month,

            COUNT_BIG(*) AS delivered_orders,

            SUM(has_review)
                AS reviewed_orders,

            AVG(average_review_score)
                AS average_review_score,

            AVG
            (
                CAST(
                    delivery_days AS DECIMAL(18, 2)
                )
            ) AS average_delivery_days,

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
            ) AS late_delivery_rate_pct,

            CAST
            (
                100.0
                * SUM
                (
                    CASE
                        WHEN is_negative_review = 1
                            THEN 1
                        ELSE 0
                    END
                )
                / NULLIF(SUM(has_review), 0)
                AS DECIMAL(10, 2)
            ) AS negative_review_rate_pct

        FROM #order_experience
        GROUP BY
            order_month
    )
    SELECT
        order_month,
        delivered_orders,
        reviewed_orders,
        average_review_score,
        average_delivery_days,
        late_delivery_rate_pct,
        negative_review_rate_pct,

        LAG(late_delivery_rate_pct) OVER
        (
            ORDER BY order_month
        ) AS previous_month_late_delivery_rate_pct,

        late_delivery_rate_pct
        - LAG(late_delivery_rate_pct) OVER
        (
            ORDER BY order_month
        ) AS late_delivery_rate_change_pp,

        average_review_score
        - LAG(average_review_score) OVER
        (
            ORDER BY order_month
        ) AS review_score_change

    FROM monthly_experience
    ORDER BY
        order_month;


    /*=========================================================================
    21. Executive Experience KPI Summary
    =========================================================================*/

    SELECT
        'Delivered orders' AS metric_name,

        CAST
        (
            COUNT_BIG(*) AS DECIMAL(18, 2)
        ) AS metric_value,

        'orders' AS metric_unit

    FROM #order_experience

    UNION ALL

    SELECT
        'Review coverage rate',

        CAST
        (
            100.0 * SUM(has_review)
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(18, 2)
        ),

        'percent'

    FROM #order_experience

    UNION ALL

    SELECT
        'Average review score',

        CAST
        (
            AVG(average_review_score)
            AS DECIMAL(18, 2)
        ),

        'score'

    FROM #order_experience

    UNION ALL

    SELECT
        'Late delivery rate',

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
            AS DECIMAL(18, 2)
        ),

        'percent'

    FROM #order_experience

    UNION ALL

    SELECT
        'Average delivery days',

        CAST
        (
            AVG
            (
                CAST(
                    delivery_days AS DECIMAL(18, 4)
                )
            )
            AS DECIMAL(18, 2)
        ),

        'days'

    FROM #order_experience

    UNION ALL

    SELECT
        'Positive review rate',

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_positive_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(18, 2)
        ),

        'percent'

    FROM #order_experience

    UNION ALL

    SELECT
        'Negative review rate',

        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN is_negative_review = 1
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(SUM(has_review), 0)
            AS DECIMAL(18, 2)
        ),

        'percent'

    FROM #order_experience

    UNION ALL

    SELECT
        'Average freight share',

        CAST
        (
            100.0
            * AVG
            (
                CAST(
                    freight_share_of_total
                    AS DECIMAL(18, 6)
                )
            )
            AS DECIMAL(18, 2)
        ),

        'percent'

    FROM #order_experience;


    /*=========================================================================
    22. Strategic Action Framework
    =========================================================================*/

    SELECT
        insight_area,
        analytical_signal,
        recommended_action,
        validation_requirement
    FROM
    (
        VALUES
            (
                'Late delivery',
                'Late orders show lower review scores or higher negative-review rates',
                'Prioritize logistics improvements and proactive delay communication',
                'Measure changes using operational monitoring and controlled communication tests'
            ),
            (
                'High freight burden',
                'Orders with high freight share show weaker satisfaction',
                'Test freight subsidies, bundling, or minimum-order thresholds',
                'Evaluate contribution margin and incremental conversion'
            ),
            (
                'Category experience risk',
                'High-volume categories combine strong GMV with weak reviews or late delivery',
                'Prioritize category-specific fulfillment and seller quality reviews',
                'Separate product, seller, and logistics effects before intervention'
            ),
            (
                'Seller experience risk',
                'High-volume sellers show elevated late delivery or negative reviews',
                'Introduce seller monitoring, service-level targets, and remediation',
                'Account for product mix and geographic delivery distance'
            ),
            (
                'Review collection',
                'Review coverage or written feedback is limited',
                'Test post-delivery review reminders',
                'Use randomized reminder assignment to estimate incremental review submission'
            ),
            (
                'Causal interpretation',
                'Delivery, freight, category, and review outcomes are associated',
                'Do not interpret descriptive differences as causal effects',
                'Use experiments or stronger causal designs before broad policy changes'
            )
    ) AS actions
    (
        insight_area,
        analytical_signal,
        recommended_action,
        validation_requirement
    );


    /*=========================================================================
    23. Interpretation Guide
    =========================================================================*/

    SELECT
        analysis_topic,
        interpretation_rule
    FROM
    (
        VALUES
            (
                'Review aggregation',
                'Source reviews are aggregated to one row per order before any broad join.'
            ),
            (
                'Category satisfaction',
                'Each review contributes once to each distinct category represented in its order.'
            ),
            (
                'Multi-category orders',
                'The same order may appear in more than one category, so category totals are not additive across categories.'
            ),
            (
                'Seller performance',
                'Orders containing multiple sellers contribute once to each participating seller.'
            ),
            (
                'Late delivery',
                'Only orders with both estimated and actual customer delivery timestamps are evaluated.'
            ),
            (
                'Freight burden',
                'Freight share is descriptive and may reflect geography, product size, or seller location.'
            ),
            (
                'Review outcomes',
                'Review score differences are associations and do not prove that delivery or freight caused satisfaction changes.'
            ),
            (
                'Partial months',
                'The first and final dataset months may contain incomplete activity.'
            )
    ) AS interpretation
    (
        analysis_topic,
        interpretation_rule
    );


    /*=========================================================================
    24. Remove Temporary Tables
    =========================================================================*/

    DROP TABLE #seller_orders;
    DROP TABLE #category_experience;
    DROP TABLE #order_categories;
    DROP TABLE #order_experience;
    DROP TABLE #reviews_by_order;


    PRINT '09_product_delivery_review_insights.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#seller_orders') IS NOT NULL
        DROP TABLE #seller_orders;

    IF OBJECT_ID('tempdb..#category_experience') IS NOT NULL
        DROP TABLE #category_experience;

    IF OBJECT_ID('tempdb..#order_categories') IS NOT NULL
        DROP TABLE #order_categories;

    IF OBJECT_ID('tempdb..#order_experience') IS NOT NULL
        DROP TABLE #order_experience;

    IF OBJECT_ID('tempdb..#reviews_by_order') IS NOT NULL
        DROP TABLE #reviews_by_order;

    PRINT '09_product_delivery_review_insights.sql failed.';

    THROW;

END CATCH;