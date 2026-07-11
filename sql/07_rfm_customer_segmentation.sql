/*
===============================================================================
File: 07_rfm_customer_segmentation.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Build an RFM customer segmentation framework using delivered orders.

RFM definitions:
    Recency:
        Days since the customer's most recent delivered purchase

    Frequency:
        Number of delivered orders

    Monetary:
        Observed delivered-order total value
        = product GMV + freight value

Customer identity:
    customer_unique_id

Scoring strategy:
    - Recency score uses quintiles, where lower recency receives a higher score
    - Monetary score uses quintiles, where higher value receives a higher score
    - Frequency score uses observed order-count thresholds because most Olist
      customers purchase only once and NTILE would split identical values

Important:
    - Raw source tables are not modified
    - Customer monetary value is an observed historical proxy
    - RFM segments are descriptive and should be refreshed as new orders arrive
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

    IF OBJECT_ID('tempdb..#rfm_base') IS NOT NULL
        DROP TABLE #rfm_base;

    IF OBJECT_ID('tempdb..#rfm_scored') IS NOT NULL
        DROP TABLE #rfm_scored;

    IF OBJECT_ID('tempdb..#rfm_segments') IS NOT NULL
        DROP TABLE #rfm_segments;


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
                'RFM population',
                'Customers with at least one delivered order'
            ),
            (
                'Recency',
                'Days between the reference date and the latest delivered purchase'
            ),
            (
                'Frequency',
                'Number of delivered orders'
            ),
            (
                'Monetary',
                'Observed total order value from delivered orders'
            ),
            (
                'Reference date',
                'One day after the latest delivered purchase timestamp'
            ),
            (
                'Persistent customer',
                'Customer identity is defined using customer_unique_id'
            )
    ) AS definitions
    (
        metric_name,
        metric_definition
    );


    /*=========================================================================
    3. Aggregate Order Items to Order Grain
    =========================================================================*/

    SELECT
        oi.order_id,
        SUM
        (
            CAST(oi.price AS DECIMAL(18, 2))
        ) AS product_gmv,
        SUM
        (
            CAST(oi.freight_value AS DECIMAL(18, 2))
        ) AS freight_value,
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
    4. Build Customer-Level RFM Base

    Grain:
        One row per customer_unique_id
    =========================================================================*/

    DECLARE @reference_date DATE;

    SELECT
        @reference_date =
            DATEADD
            (
                DAY,
                1,
                MAX(CAST(o.order_purchase_timestamp AS DATE))
            )
    FROM dbo.olist_orders_dataset AS o
    WHERE
        o.order_status = 'delivered'
        AND o.order_purchase_timestamp IS NOT NULL;


    SELECT
        c.customer_unique_id,

        MIN(o.order_purchase_timestamp)
            AS first_delivered_purchase,

        MAX(o.order_purchase_timestamp)
            AS last_delivered_purchase,

        DATEDIFF
        (
            DAY,
            MAX(CAST(o.order_purchase_timestamp AS DATE)),
            @reference_date
        ) AS recency_days,

        COUNT_BIG(DISTINCT o.order_id)
            AS frequency_orders,

        SUM(i.product_gmv)
            AS monetary_product_gmv,

        SUM(i.freight_value)
            AS monetary_freight_value,

        SUM(i.total_order_value)
            AS monetary_total_order_value,

        AVG(i.total_order_value)
            AS average_order_value,

        MAX(c.customer_state)
            AS customer_state

    INTO #rfm_base
    FROM dbo.olist_orders_dataset AS o
    INNER JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id
    INNER JOIN #items_by_order AS i
        ON i.order_id = o.order_id
    WHERE
        o.order_status = 'delivered'
        AND c.customer_unique_id IS NOT NULL
        AND o.order_purchase_timestamp IS NOT NULL
    GROUP BY
        c.customer_unique_id;


    CREATE UNIQUE CLUSTERED INDEX
        CX_rfm_base
    ON #rfm_base
    (
        customer_unique_id
    );


    /*=========================================================================
    5. Validate RFM Base
    =========================================================================*/

    SELECT
        COUNT_BIG(*) AS rfm_customers,
        COUNT_BIG(DISTINCT customer_unique_id)
            AS unique_rfm_customers,
        MIN(recency_days) AS minimum_recency_days,
        MAX(recency_days) AS maximum_recency_days,
        MIN(frequency_orders) AS minimum_frequency,
        MAX(frequency_orders) AS maximum_frequency,
        MIN(monetary_total_order_value) AS minimum_monetary_value,
        MAX(monetary_total_order_value) AS maximum_monetary_value,
        @reference_date AS reference_date
    FROM #rfm_base;


    /*=========================================================================
    6. Review Frequency Distribution

    This output demonstrates why frequency is not scored with NTILE.
    =========================================================================*/

    SELECT
        frequency_orders,
        COUNT_BIG(*) AS customer_count,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS customer_share_pct
    FROM #rfm_base
    GROUP BY
        frequency_orders
    ORDER BY
        frequency_orders;


    /*=========================================================================
    7. Create RFM Scores

    Recency:
        NTILE ordered descending so the most recent customers receive 5

    Monetary:
        NTILE ordered ascending so the highest-value customers receive 5

    Frequency:
        Rule-based thresholds to avoid assigning different scores to customers
        with the same order count
    =========================================================================*/

    WITH percentile_scores AS
    (
        SELECT
            r.*,

            NTILE(5) OVER
            (
                ORDER BY
                    recency_days DESC,
                    customer_unique_id
            ) AS recency_score,

            NTILE(5) OVER
            (
                ORDER BY
                    monetary_total_order_value ASC,
                    customer_unique_id
            ) AS monetary_score
        FROM #rfm_base AS r
    )
    SELECT
        customer_unique_id,
        first_delivered_purchase,
        last_delivered_purchase,
        recency_days,
        frequency_orders,
        monetary_product_gmv,
        monetary_freight_value,
        monetary_total_order_value,
        average_order_value,
        customer_state,
        recency_score,

        CASE
            WHEN frequency_orders = 1 THEN 1
            WHEN frequency_orders = 2 THEN 3
            WHEN frequency_orders = 3 THEN 4
            WHEN frequency_orders >= 4 THEN 5
        END AS frequency_score,

        monetary_score,

        CONCAT
        (
            recency_score,
            CASE
                WHEN frequency_orders = 1 THEN 1
                WHEN frequency_orders = 2 THEN 3
                WHEN frequency_orders = 3 THEN 4
                WHEN frequency_orders >= 4 THEN 5
            END,
            monetary_score
        ) AS rfm_code

    INTO #rfm_scored
    FROM percentile_scores;


    CREATE UNIQUE CLUSTERED INDEX
        CX_rfm_scored
    ON #rfm_scored
    (
        customer_unique_id
    );


    /*=========================================================================
    8. Validate Score Distribution
    =========================================================================*/

    SELECT
        recency_score,
        COUNT_BIG(*) AS customers
    FROM #rfm_scored
    GROUP BY
        recency_score
    ORDER BY
        recency_score;


    SELECT
        frequency_score,
        MIN(frequency_orders) AS minimum_orders,
        MAX(frequency_orders) AS maximum_orders,
        COUNT_BIG(*) AS customers
    FROM #rfm_scored
    GROUP BY
        frequency_score
    ORDER BY
        frequency_score;


    SELECT
        monetary_score,
        MIN(monetary_total_order_value) AS minimum_customer_value,
        MAX(monetary_total_order_value) AS maximum_customer_value,
        COUNT_BIG(*) AS customers
    FROM #rfm_scored
    GROUP BY
        monetary_score
    ORDER BY
        monetary_score;


    /*=========================================================================
9. Assign Business RFM Segments
=========================================================================*/

SELECT
    *,

    CASE
        WHEN
            recency_score >= 4
            AND frequency_score >= 4
            AND monetary_score >= 4
            THEN 'Champions'

        WHEN
            recency_score >= 3
            AND frequency_score >= 3
            AND monetary_score >= 3
            THEN 'Loyal Customers'

        WHEN
            recency_score = 5
            AND frequency_score = 1
            THEN 'New Customers'

        WHEN
            recency_score >= 4
            AND frequency_score IN (1, 3)
            AND monetary_score >= 3
            THEN 'Potential Loyalists'

        WHEN
            recency_score = 3
            AND frequency_score = 1
            THEN 'Promising'

        WHEN
            recency_score IN (2, 3)
            AND frequency_score >= 3
            THEN 'Needs Attention'

        WHEN
            recency_score = 1
            AND frequency_score >= 3
            AND monetary_score >= 4
            THEN 'Cannot Lose Them'

        WHEN
            recency_score <= 2
            AND frequency_score >= 4
            THEN 'At Risk'

        WHEN
            recency_score <= 2
            AND frequency_score = 1
            THEN 'Hibernating'

        ELSE 'Low Engagement'
    END AS rfm_segment,

    CASE
        WHEN
            recency_score >= 4
            AND frequency_score >= 4
            AND monetary_score >= 4
            THEN 1

        WHEN
            recency_score >= 3
            AND frequency_score >= 3
            AND monetary_score >= 3
            THEN 2

        WHEN
            recency_score = 5
            AND frequency_score = 1
            THEN 3

        WHEN
            recency_score >= 4
            AND frequency_score IN (1, 3)
            AND monetary_score >= 3
            THEN 4

        WHEN
            recency_score = 3
            AND frequency_score = 1
            THEN 5

        WHEN
            recency_score IN (2, 3)
            AND frequency_score >= 3
            THEN 6

        WHEN
            recency_score = 1
            AND frequency_score >= 3
            AND monetary_score >= 4
            THEN 7

        WHEN
            recency_score <= 2
            AND frequency_score >= 4
            THEN 8

        WHEN
            recency_score <= 2
            AND frequency_score = 1
            THEN 9

        ELSE 10
    END AS segment_order

INTO #rfm_segments
FROM #rfm_scored;


    /*=========================================================================
    10. RFM Segment Summary
    =========================================================================*/

    SELECT
        rfm_segment,
        COUNT_BIG(*) AS customers,

        AVG
        (
            CAST(recency_days AS DECIMAL(18, 2))
        ) AS average_recency_days,

        AVG
        (
            CAST(frequency_orders AS DECIMAL(18, 4))
        ) AS average_frequency_orders,

        AVG(monetary_total_order_value)
            AS average_monetary_value,

        SUM(monetary_total_order_value)
            AS total_monetary_value,

        AVG(average_order_value)
            AS average_order_value,

        CAST
        (
            100.0 * COUNT_BIG(*)
            / SUM(COUNT_BIG(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS customer_share_pct,

        CAST
        (
            100.0 * SUM(monetary_total_order_value)
            / SUM(SUM(monetary_total_order_value)) OVER ()
            AS DECIMAL(10, 2)
        ) AS monetary_share_pct

    FROM #rfm_segments
    GROUP BY
        rfm_segment,
        segment_order
    ORDER BY
        segment_order;


    /*=========================================================================
    11. Segment Retention and Lifecycle Profile
    =========================================================================*/

    SELECT
        rfm_segment,
        COUNT_BIG(*) AS customers,

        SUM
        (
            CASE
                WHEN frequency_orders >= 2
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
                    WHEN frequency_orders >= 2
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS repeat_customer_rate_pct,

        AVG
        (
            CAST
            (
                DATEDIFF
                (
                    DAY,
                    first_delivered_purchase,
                    last_delivered_purchase
                ) AS DECIMAL(18, 2)
            )
        ) AS average_customer_lifecycle_days

    FROM #rfm_segments
    GROUP BY
        rfm_segment,
        segment_order
    ORDER BY
        segment_order;


    /*=========================================================================
    12. RFM Segment by Customer State
    =========================================================================*/

    SELECT
        customer_state,
        rfm_segment,
        COUNT_BIG(*) AS customers,
        SUM(monetary_total_order_value)
            AS total_monetary_value,

        DENSE_RANK() OVER
        (
            PARTITION BY customer_state
            ORDER BY COUNT_BIG(*) DESC
        ) AS segment_rank_within_state

    FROM #rfm_segments
    GROUP BY
        customer_state,
        rfm_segment
    ORDER BY
        customer_state,
        segment_rank_within_state,
        rfm_segment;


    /*=========================================================================
    13. High-Value At-Risk Customers
    =========================================================================*/

    SELECT TOP (100)
        customer_unique_id,
        customer_state,
        recency_days,
        frequency_orders,
        monetary_total_order_value,
        average_order_value,
        recency_score,
        frequency_score,
        monetary_score,
        rfm_code,
        rfm_segment
    FROM #rfm_segments
    WHERE
        rfm_segment IN
        (
            'At Risk',
            'Cannot Lose Them',
            'Needs Attention'
        )
    ORDER BY
        monetary_total_order_value DESC,
        recency_days DESC;


    /*=========================================================================
    14. Best Customers
    =========================================================================*/

    SELECT TOP (100)
        customer_unique_id,
        customer_state,
        recency_days,
        frequency_orders,
        monetary_total_order_value,
        average_order_value,
        rfm_code,
        rfm_segment
    FROM #rfm_segments
    WHERE
        rfm_segment IN
        (
            'Champions',
            'Loyal Customers'
        )
    ORDER BY
        monetary_total_order_value DESC,
        frequency_orders DESC,
        recency_days ASC;


    /*=========================================================================
    15. Recommended Action by RFM Segment
    =========================================================================*/

    SELECT
        rfm_segment,
        recommended_action,
        primary_business_objective
    FROM
    (
        VALUES
            (
                'Champions',
                'Offer loyalty recognition, early access, and referral incentives.',
                'Protect and expand high-value relationships'
            ),
            (
                'Loyal Customers',
                'Use cross-sell, replenishment reminders, and loyalty benefits.',
                'Increase purchase frequency and basket breadth'
            ),
            (
                'New Customers',
                'Deliver onboarding, education, and second-purchase incentives.',
                'Convert first-time buyers into repeat customers'
            ),
            (
                'Potential Loyalists',
                'Use personalized recommendations and timely follow-up campaigns.',
                'Develop repeat-purchase habits'
            ),
            (
                'Promising',
                'Test low-cost engagement and product-discovery messaging.',
                'Increase engagement before customers become inactive'
            ),
            (
                'Needs Attention',
                'Use targeted win-back messages based on prior categories.',
                'Prevent further disengagement'
            ),
            (
                'At Risk',
                'Prioritize high-value customers for controlled win-back tests.',
                'Recover previously valuable customers'
            ),
            (
                'Cannot Lose Them',
                'Use high-touch retention treatment and service recovery.',
                'Retain historically valuable customers'
            ),
            (
                'Hibernating',
                'Use low-cost reactivation campaigns or suppress costly outreach.',
                'Test efficient reactivation'
            ),
            (
                'Low Engagement',
                'Limit expensive incentives and use broad low-cost communication.',
                'Control retention spending'
            )
    ) AS actions
    (
        rfm_segment,
        recommended_action,
        primary_business_objective
    );


    /*=========================================================================
    16. RFM KPI Summary
    =========================================================================*/

    SELECT
        'RFM customers' AS metric_name,
        CAST
        (
            COUNT_BIG(*) AS DECIMAL(18, 2)
        ) AS metric_value,
        'customers' AS metric_unit
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Repeat customers',
        CAST
        (
            SUM
            (
                CASE
                    WHEN frequency_orders >= 2
                        THEN 1
                    ELSE 0
                END
            ) AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Repeat customer rate',
        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN frequency_orders >= 2
                        THEN 1
                    ELSE 0
                END
            )
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(18, 2)
        ),
        'percent'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Champions',
        CAST
        (
            SUM
            (
                CASE
                    WHEN rfm_segment = 'Champions'
                        THEN 1
                    ELSE 0
                END
            ) AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'At-risk high-priority customers',
        CAST
        (
            SUM
            (
                CASE
                    WHEN rfm_segment IN
                    (
                        'At Risk',
                        'Cannot Lose Them',
                        'Needs Attention'
                    )
                    THEN 1
                    ELSE 0
                END
            ) AS DECIMAL(18, 2)
        ),
        'customers'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Total observed monetary value',
        CAST
        (
            SUM(monetary_total_order_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Average recency',
        CAST
        (
            AVG
            (
                CAST(recency_days AS DECIMAL(18, 4))
            ) AS DECIMAL(18, 2)
        ),
        'days'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Average frequency',
        CAST
        (
            AVG
            (
                CAST(frequency_orders AS DECIMAL(18, 4))
            ) AS DECIMAL(18, 2)
        ),
        'orders'
    FROM #rfm_segments

    UNION ALL

    SELECT
        'Average monetary value',
        CAST
        (
            AVG(monetary_total_order_value)
            AS DECIMAL(18, 2)
        ),
        'currency units'
    FROM #rfm_segments;


    /*=========================================================================
    17. Interpretation Guide
    =========================================================================*/

    SELECT
        analysis_topic,
        interpretation_rule
    FROM
    (
        VALUES
            (
                'Recency',
                'Lower recency indicates more recent customer activity.'
            ),
            (
                'Frequency',
                'Frequency uses actual delivered-order thresholds because most customers purchased only once.'
            ),
            (
                'Monetary',
                'Monetary value represents observed historical order value, not predicted future CLV.'
            ),
            (
                'Segment refresh',
                'RFM scores and segments should be recalculated as new transactions arrive.'
            ),
            (
                'At-risk customers',
                'High historical value does not guarantee responsiveness to a win-back campaign.'
            ),
            (
                'Campaign design',
                'Segment-based actions should be validated through randomized experiments.'
            ),
            (
                'Causal interpretation',
                'RFM segments describe behavior and do not identify causal treatment effects.'
            )
    ) AS interpretation
    (
        analysis_topic,
        interpretation_rule
    );


    /*=========================================================================
    18. Remove Temporary Tables
    =========================================================================*/

    DROP TABLE #rfm_segments;
    DROP TABLE #rfm_scored;
    DROP TABLE #rfm_base;
    DROP TABLE #items_by_order;


    PRINT '07_rfm_customer_segmentation.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#rfm_segments') IS NOT NULL
        DROP TABLE #rfm_segments;

    IF OBJECT_ID('tempdb..#rfm_scored') IS NOT NULL
        DROP TABLE #rfm_scored;

    IF OBJECT_ID('tempdb..#rfm_base') IS NOT NULL
        DROP TABLE #rfm_base;

    IF OBJECT_ID('tempdb..#items_by_order') IS NOT NULL
        DROP TABLE #items_by_order;

    PRINT '07_rfm_customer_segmentation.sql failed.';

    THROW;

END CATCH;