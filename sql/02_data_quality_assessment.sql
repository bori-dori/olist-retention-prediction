/*
===============================================================================
File: 02_data_quality_assessment.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Assess raw-source data quality before schema optimization and analysis.

Scope:
    - Candidate and composite key validation
    - Exact duplicate detection
    - Required identifier checks
    - Referential-integrity checks
    - Numerical business-rule validation
    - Order lifecycle timestamp validation
    - Status-dependent timestamp review
    - Geographic coordinate validation
    - Product-category translation coverage
    - Missing-value profiling
    - Consolidated quality assessment

Important:
    This script is read-only.
    It does not update, delete, or alter source data.

Assessment policy:
    - ERROR:
        Structural problems that could invalidate joins, identifiers,
        monetary values, scores, or core analysis.
    - WARNING:
        Source-data exceptions that require downstream filtering,
        aggregation, labeling, or missing-value handling.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Create Consolidated Quality-Check Table
    =========================================================================*/

    IF OBJECT_ID('tempdb..#quality_checks') IS NOT NULL
        DROP TABLE #quality_checks;

    CREATE TABLE #quality_checks
    (
        check_id INT IDENTITY(1, 1) NOT NULL PRIMARY KEY,
        check_category NVARCHAR(100) NOT NULL,
        table_name SYSNAME NOT NULL,
        check_name NVARCHAR(250) NOT NULL,
        issue_count BIGINT NOT NULL,
        severity NVARCHAR(20) NOT NULL,
        interpretation NVARCHAR(1000) NULL
    );


    /*=========================================================================
    2. Candidate-Key and Composite-Key Validation
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_customers_dataset',
        'Missing customer_id',
        COUNT_BIG(*),
        'ERROR',
        'customer_id should identify every customer-table row.'
    FROM dbo.olist_customers_dataset
    WHERE customer_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_customers_dataset',
        'Duplicated customer_id rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'customer_id is expected to be unique.'
    FROM
    (
        SELECT
            customer_id,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_customers_dataset
        WHERE customer_id IS NOT NULL
        GROUP BY
            customer_id
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_orders_dataset',
        'Missing order_id',
        COUNT_BIG(*),
        'ERROR',
        'order_id should identify every order.'
    FROM dbo.olist_orders_dataset
    WHERE order_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_orders_dataset',
        'Duplicated order_id rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'order_id is expected to be unique.'
    FROM
    (
        SELECT
            order_id,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_orders_dataset
        WHERE order_id IS NOT NULL
        GROUP BY
            order_id
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_products_dataset',
        'Missing product_id',
        COUNT_BIG(*),
        'ERROR',
        'product_id should identify every product record.'
    FROM dbo.olist_products_dataset
    WHERE product_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_products_dataset',
        'Duplicated product_id rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'product_id is expected to be unique.'
    FROM
    (
        SELECT
            product_id,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_products_dataset
        WHERE product_id IS NOT NULL
        GROUP BY
            product_id
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_sellers_dataset',
        'Missing seller_id',
        COUNT_BIG(*),
        'ERROR',
        'seller_id should identify every seller record.'
    FROM dbo.olist_sellers_dataset
    WHERE seller_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_sellers_dataset',
        'Duplicated seller_id rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'seller_id is expected to be unique.'
    FROM
    (
        SELECT
            seller_id,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_sellers_dataset
        WHERE seller_id IS NOT NULL
        GROUP BY
            seller_id
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Composite key',
        'olist_order_items_dataset',
        'Duplicated order_id and order_item_id combinations',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'The order-item sequence should be unique within each order.'
    FROM
    (
        SELECT
            order_id,
            order_item_id,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_order_items_dataset
        WHERE
            order_id IS NOT NULL
            AND order_item_id IS NOT NULL
        GROUP BY
            order_id,
            order_item_id
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Composite key',
        'olist_order_payments_dataset',
        'Duplicated order_id and payment_sequential combinations',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'The payment sequence should be unique within each order.'
    FROM
    (
        SELECT
            order_id,
            payment_sequential,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_order_payments_dataset
        WHERE
            order_id IS NOT NULL
            AND payment_sequential IS NOT NULL
        GROUP BY
            order_id,
            payment_sequential
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'olist_order_reviews_dataset',
        'Rows with duplicated review_id',
        COUNT_BIG(*),
        'WARNING',
        'review_id is not treated as a reliable standalone primary key. '
        + 'Reviews should be aggregated at the order level before joining.'
    FROM dbo.olist_order_reviews_dataset
    WHERE review_id IN
    (
        SELECT
            review_id
        FROM dbo.olist_order_reviews_dataset
        WHERE review_id IS NOT NULL
        GROUP BY
            review_id
        HAVING COUNT_BIG(*) > 1
    );


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'product_category_name_translation',
        'Missing Portuguese category name',
        COUNT_BIG(*),
        'ERROR',
        'Every translation row should contain a Portuguese source category.'
    FROM dbo.product_category_name_translation
    WHERE product_category_name IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Candidate key',
        'product_category_name_translation',
        'Duplicated Portuguese category names',
        COALESCE(SUM(duplicate_count - 1), 0),
        'ERROR',
        'Each Portuguese category should map to one English category.'
    FROM
    (
        SELECT
            product_category_name,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.product_category_name_translation
        WHERE product_category_name IS NOT NULL
        GROUP BY
            product_category_name
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    /*=========================================================================
    3. Missing Required Identifier Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing identifier',
        'olist_customers_dataset',
        'Missing customer_unique_id',
        COUNT_BIG(*),
        'ERROR',
        'customer_unique_id is required for persistent customer analysis.'
    FROM dbo.olist_customers_dataset
    WHERE customer_unique_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing identifier',
        'olist_orders_dataset',
        'Missing customer_id',
        COUNT_BIG(*),
        'ERROR',
        'Every order should reference a customer record.'
    FROM dbo.olist_orders_dataset
    WHERE customer_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing identifier',
        'olist_order_items_dataset',
        'Rows missing order_id, order_item_id, product_id, or seller_id',
        COUNT_BIG(*),
        'ERROR',
        'Order-item records require all relational identifiers.'
    FROM dbo.olist_order_items_dataset
    WHERE
        order_id IS NULL
        OR order_item_id IS NULL
        OR product_id IS NULL
        OR seller_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing identifier',
        'olist_order_payments_dataset',
        'Rows missing order_id or payment_sequential',
        COUNT_BIG(*),
        'ERROR',
        'Payment records require order and sequence identifiers.'
    FROM dbo.olist_order_payments_dataset
    WHERE
        order_id IS NULL
        OR payment_sequential IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing identifier',
        'olist_order_reviews_dataset',
        'Rows missing order_id or review_id',
        COUNT_BIG(*),
        'ERROR',
        'Review records require order and review identifiers.'
    FROM dbo.olist_order_reviews_dataset
    WHERE
        order_id IS NULL
        OR review_id IS NULL;


    /*=========================================================================
    4. Exact Duplicate-Row Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_customers_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical customer rows should be investigated before removal.'
    FROM
    (
        SELECT
            customer_id,
            customer_unique_id,
            customer_zip_code_prefix,
            customer_city,
            customer_state,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_customers_dataset
        GROUP BY
            customer_id,
            customer_unique_id,
            customer_zip_code_prefix,
            customer_city,
            customer_state
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_orders_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical order rows should be investigated.'
    FROM
    (
        SELECT
            order_id,
            customer_id,
            order_status,
            order_purchase_timestamp,
            order_approved_at,
            order_delivered_carrier_date,
            order_delivered_customer_date,
            order_estimated_delivery_date,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_orders_dataset
        GROUP BY
            order_id,
            customer_id,
            order_status,
            order_purchase_timestamp,
            order_approved_at,
            order_delivered_carrier_date,
            order_delivered_customer_date,
            order_estimated_delivery_date
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_order_items_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical order-item rows should be investigated.'
    FROM
    (
        SELECT
            order_id,
            order_item_id,
            product_id,
            seller_id,
            shipping_limit_date,
            price,
            freight_value,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_order_items_dataset
        GROUP BY
            order_id,
            order_item_id,
            product_id,
            seller_id,
            shipping_limit_date,
            price,
            freight_value
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_order_payments_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical payment rows should be investigated.'
    FROM
    (
        SELECT
            order_id,
            payment_sequential,
            payment_type,
            payment_installments,
            payment_value,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_order_payments_dataset
        GROUP BY
            order_id,
            payment_sequential,
            payment_type,
            payment_installments,
            payment_value
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_order_reviews_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical review rows should be investigated before removal.'
    FROM
    (
        SELECT
            review_id,
            order_id,
            review_score,
            review_comment_title,
            review_comment_message,
            review_creation_date,
            review_answer_timestamp,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_order_reviews_dataset
        GROUP BY
            review_id,
            order_id,
            review_score,
            review_comment_title,
            review_comment_message,
            review_creation_date,
            review_answer_timestamp
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_products_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical product rows should be investigated.'
    FROM
    (
        SELECT
            product_id,
            product_category_name,
            product_name_lenght,
            product_description_lenght,
            product_photos_qty,
            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_products_dataset
        GROUP BY
            product_id,
            product_category_name,
            product_name_lenght,
            product_description_lenght,
            product_photos_qty,
            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'olist_sellers_dataset',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Fully identical seller rows should be investigated.'
    FROM
    (
        SELECT
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.olist_sellers_dataset
        GROUP BY
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Exact duplicate',
        'product_category_name_translation',
        'Exact duplicate rows',
        COALESCE(SUM(duplicate_count - 1), 0),
        'WARNING',
        'Exact duplicate translation rows should be investigated.'
    FROM
    (
        SELECT
            product_category_name,
            product_category_name_english,
            COUNT_BIG(*) AS duplicate_count
        FROM dbo.product_category_name_translation
        GROUP BY
            product_category_name,
            product_category_name_english
        HAVING COUNT_BIG(*) > 1
    ) AS duplicates;


    /*=========================================================================
    5. Referential-Integrity Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_orders_dataset',
        'Orders with unmatched customer_id',
        COUNT_BIG(*),
        'ERROR',
        'Every order should match a customer record.'
    FROM dbo.olist_orders_dataset AS o
    LEFT JOIN dbo.olist_customers_dataset AS c
        ON c.customer_id = o.customer_id
    WHERE
        o.customer_id IS NOT NULL
        AND c.customer_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_order_items_dataset',
        'Order items with unmatched order_id',
        COUNT_BIG(*),
        'ERROR',
        'Every order item should match an order.'
    FROM dbo.olist_order_items_dataset AS oi
    LEFT JOIN dbo.olist_orders_dataset AS o
        ON o.order_id = oi.order_id
    WHERE
        oi.order_id IS NOT NULL
        AND o.order_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_order_items_dataset',
        'Order items with unmatched product_id',
        COUNT_BIG(*),
        'ERROR',
        'Every order item should match a product record.'
    FROM dbo.olist_order_items_dataset AS oi
    LEFT JOIN dbo.olist_products_dataset AS p
        ON p.product_id = oi.product_id
    WHERE
        oi.product_id IS NOT NULL
        AND p.product_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_order_items_dataset',
        'Order items with unmatched seller_id',
        COUNT_BIG(*),
        'ERROR',
        'Every order item should match a seller record.'
    FROM dbo.olist_order_items_dataset AS oi
    LEFT JOIN dbo.olist_sellers_dataset AS s
        ON s.seller_id = oi.seller_id
    WHERE
        oi.seller_id IS NOT NULL
        AND s.seller_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_order_payments_dataset',
        'Payment rows with unmatched order_id',
        COUNT_BIG(*),
        'ERROR',
        'Every payment row should match an order.'
    FROM dbo.olist_order_payments_dataset AS p
    LEFT JOIN dbo.olist_orders_dataset AS o
        ON o.order_id = p.order_id
    WHERE
        p.order_id IS NOT NULL
        AND o.order_id IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Referential integrity',
        'olist_order_reviews_dataset',
        'Review rows with unmatched order_id',
        COUNT_BIG(*),
        'ERROR',
        'Every review row should match an order.'
    FROM dbo.olist_order_reviews_dataset AS r
    LEFT JOIN dbo.olist_orders_dataset AS o
        ON o.order_id = r.order_id
    WHERE
        r.order_id IS NOT NULL
        AND o.order_id IS NULL;


    /*=========================================================================
    6. Numerical Business-Rule Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_items_dataset',
        'Rows with missing or non-positive price',
        COUNT_BIG(*),
        'ERROR',
        'Product price should be present and greater than zero.'
    FROM dbo.olist_order_items_dataset
    WHERE
        price IS NULL
        OR price <= 0;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_items_dataset',
        'Rows with missing or negative freight_value',
        COUNT_BIG(*),
        'ERROR',
        'Freight value should be present and non-negative.'
    FROM dbo.olist_order_items_dataset
    WHERE
        freight_value IS NULL
        OR freight_value < 0;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_payments_dataset',
        'Rows with missing or negative payment_value',
        COUNT_BIG(*),
        'ERROR',
        'Payment value should be present and non-negative.'
    FROM dbo.olist_order_payments_dataset
    WHERE
        payment_value IS NULL
        OR payment_value < 0;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_payments_dataset',
        'Rows with zero payment_value',
        COUNT_BIG(*),
        'WARNING',
        'Zero-value payment rows may reflect vouchers or source-data exceptions.'
    FROM dbo.olist_order_payments_dataset
    WHERE payment_value = 0;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_payments_dataset',
        'Rows with missing or non-positive payment_installments',
        COUNT_BIG(*),
        'WARNING',
        'Zero or missing installments require downstream handling.'
    FROM dbo.olist_order_payments_dataset
    WHERE
        payment_installments IS NULL
        OR payment_installments <= 0;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_order_reviews_dataset',
        'Review scores outside 1 through 5',
        COUNT_BIG(*),
        'ERROR',
        'Review score must be between one and five.'
    FROM dbo.olist_order_reviews_dataset
    WHERE
        review_score IS NULL
        OR review_score < 1
        OR review_score > 5;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Numerical rule',
        'olist_products_dataset',
        'Rows with non-positive product dimensions',
        COUNT_BIG(*),
        'WARNING',
        'Present product dimensions and weight should be greater than zero.'
    FROM dbo.olist_products_dataset
    WHERE
        (
            product_weight_g IS NOT NULL
            AND product_weight_g <= 0
        )
        OR
        (
            product_length_cm IS NOT NULL
            AND product_length_cm <= 0
        )
        OR
        (
            product_height_cm IS NOT NULL
            AND product_height_cm <= 0
        )
        OR
        (
            product_width_cm IS NOT NULL
            AND product_width_cm <= 0
        );


    /*=========================================================================
    7. Order Lifecycle Date Validation
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Date sequence',
        'olist_orders_dataset',
        'Approval timestamp before purchase timestamp',
        COUNT_BIG(*),
        'WARNING',
        'Source timestamp anomaly. Retain the order for commercial analysis '
        + 'but exclude or null this duration in approval-time analysis.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_approved_at IS NOT NULL
        AND order_purchase_timestamp IS NOT NULL
        AND order_approved_at < order_purchase_timestamp;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
    'Date sequence',
    'olist_orders_dataset',
    'Carrier timestamp before purchase timestamp',
    COUNT_BIG(*),
    'WARNING',
    'Source timestamp anomaly. Retain the order for commercial analysis '
    + 'but exclude or null logistics-duration features when the carrier '
    + 'timestamp precedes the purchase timestamp.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_delivered_carrier_date IS NOT NULL
        AND order_purchase_timestamp IS NOT NULL
        AND order_delivered_carrier_date < order_purchase_timestamp;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Date sequence',
        'olist_orders_dataset',
        'Customer delivery timestamp before purchase timestamp',
        COUNT_BIG(*),
        'ERROR',
        'Customer delivery should not occur before purchase.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_delivered_customer_date IS NOT NULL
        AND order_purchase_timestamp IS NOT NULL
        AND order_delivered_customer_date < order_purchase_timestamp;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Date sequence',
        'olist_orders_dataset',
        'Customer delivery timestamp before carrier timestamp',
        COUNT_BIG(*),
        'WARNING',
        'Source timestamp anomaly. Retain the order for commercial analysis '
        + 'but exclude or null delivery-duration features requiring valid '
        + 'carrier-to-customer chronology.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_delivered_customer_date IS NOT NULL
        AND order_delivered_carrier_date IS NOT NULL
        AND order_delivered_customer_date
            < order_delivered_carrier_date;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Date sequence',
        'olist_order_items_dataset',
        'Shipping-limit timestamp before order purchase',
        COUNT_BIG(*),
        'WARNING',
        'Shipping-limit timestamps should generally not precede purchase.'
    FROM dbo.olist_order_items_dataset AS oi
    INNER JOIN dbo.olist_orders_dataset AS o
        ON o.order_id = oi.order_id
    WHERE
        oi.shipping_limit_date IS NOT NULL
        AND o.order_purchase_timestamp IS NOT NULL
        AND oi.shipping_limit_date < o.order_purchase_timestamp;


    /*=========================================================================
    8. Status-Dependent Timestamp Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Status consistency',
        'olist_orders_dataset',
        'Delivered orders missing customer delivery timestamp',
        COUNT_BIG(*),
        'WARNING',
        'Retain these orders for commercial analysis but exclude them from '
        + 'delivery-duration and late-delivery calculations.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_status = 'delivered'
        AND order_delivered_customer_date IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Status consistency',
        'olist_orders_dataset',
        'Delivered orders missing carrier timestamp',
        COUNT_BIG(*),
        'WARNING',
        'Retain these orders but exclude carrier-handoff duration features.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_status = 'delivered'
        AND order_delivered_carrier_date IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Status consistency',
        'olist_orders_dataset',
        'Canceled orders containing customer delivery timestamp',
        COUNT_BIG(*),
        'WARNING',
        'Canceled orders with customer-delivery timestamps require review. '
        + 'Canceled orders remain excluded from commercial KPI calculations.'
    FROM dbo.olist_orders_dataset
    WHERE
        order_status = 'canceled'
        AND order_delivered_customer_date IS NOT NULL;


    /*=========================================================================
    9. Geographic Coordinate Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Geographic rule',
        'olist_geolocation_dataset',
        'Rows with missing or invalid latitude',
        COUNT_BIG(*),
        'ERROR',
        'Latitude must be present and between negative 90 and positive 90.'
    FROM dbo.olist_geolocation_dataset
    WHERE
        geolocation_lat IS NULL
        OR geolocation_lat < -90
        OR geolocation_lat > 90;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Geographic rule',
        'olist_geolocation_dataset',
        'Rows with missing or invalid longitude',
        COUNT_BIG(*),
        'ERROR',
        'Longitude must be present and between negative 180 and positive 180.'
    FROM dbo.olist_geolocation_dataset
    WHERE
        geolocation_lng IS NULL
        OR geolocation_lng < -180
        OR geolocation_lng > 180;


    /*=========================================================================
    10. Product-Category Translation and Missing-Attribute Checks
    =========================================================================*/

    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Translation coverage',
        'olist_products_dataset',
        'Products with category missing from translation table',
        COUNT_BIG(*),
        'WARNING',
        'Untranslated categories should be labeled unknown downstream.'
    FROM dbo.olist_products_dataset AS p
    LEFT JOIN dbo.product_category_name_translation AS t
        ON t.product_category_name = p.product_category_name
    WHERE
        p.product_category_name IS NOT NULL
        AND t.product_category_name IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing attribute',
        'olist_products_dataset',
        'Products missing category name',
        COUNT_BIG(*),
        'WARNING',
        'Missing categories are retained and labeled unknown downstream.'
    FROM dbo.olist_products_dataset
    WHERE product_category_name IS NULL;


    INSERT INTO #quality_checks
    (
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        interpretation
    )
    SELECT
        'Missing attribute',
        'olist_products_dataset',
        'Products missing one or more physical measurements',
        COUNT_BIG(*),
        'WARNING',
        'Missing dimensions affect freight and product-feature analyses.'
    FROM dbo.olist_products_dataset
    WHERE
        product_weight_g IS NULL
        OR product_length_cm IS NULL
        OR product_height_cm IS NULL
        OR product_width_cm IS NULL;


    /*=========================================================================
    11. Missing-Value Overview
    =========================================================================*/

    SELECT
        'orders' AS dataset,
        SUM
        (
            CASE
                WHEN order_approved_at IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_order_approved_at,
        SUM
        (
            CASE
                WHEN order_delivered_carrier_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_carrier_date,
        SUM
        (
            CASE
                WHEN order_delivered_customer_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_customer_delivery_date,
        SUM
        (
            CASE
                WHEN order_estimated_delivery_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_estimated_delivery_date
    FROM dbo.olist_orders_dataset;


    SELECT
        'reviews' AS dataset,
        SUM
        (
            CASE
                WHEN review_comment_title IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_review_title,
        SUM
        (
            CASE
                WHEN review_comment_message IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_review_message,
        SUM
        (
            CASE
                WHEN review_creation_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_review_creation_date,
        SUM
        (
            CASE
                WHEN review_answer_timestamp IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_review_answer_timestamp
    FROM dbo.olist_order_reviews_dataset;


    SELECT
        'products' AS dataset,
        SUM
        (
            CASE
                WHEN product_category_name IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_category,
        SUM
        (
            CASE
                WHEN product_weight_g IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_weight,
        SUM
        (
            CASE
                WHEN product_length_cm IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_length,
        SUM
        (
            CASE
                WHEN product_height_cm IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_height,
        SUM
        (
            CASE
                WHEN product_width_cm IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_width
    FROM dbo.olist_products_dataset;


    /*=========================================================================
    12. Order-Status Missing-Date Profile
    =========================================================================*/

    SELECT
        order_status,
        COUNT_BIG(*) AS order_count,
        SUM
        (
            CASE
                WHEN order_approved_at IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_approval_count,
        SUM
        (
            CASE
                WHEN order_delivered_carrier_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_carrier_count,
        SUM
        (
            CASE
                WHEN order_delivered_customer_date IS NULL THEN 1
                ELSE 0
            END
        ) AS missing_customer_delivery_count,
        CAST
        (
            100.0
            * SUM
            (
                CASE
                    WHEN order_delivered_customer_date IS NULL THEN 1
                    ELSE 0
                END
            )
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(10, 2)
        ) AS missing_customer_delivery_pct
    FROM dbo.olist_orders_dataset
    GROUP BY
        order_status
    ORDER BY
        order_count DESC;


    /*=========================================================================
    13. Detailed Review-ID Duplication Sample
    =========================================================================*/

    SELECT TOP (20)
        review_id,
        order_id,
        review_score,
        review_creation_date,
        review_answer_timestamp
    FROM dbo.olist_order_reviews_dataset
    WHERE review_id IN
    (
        SELECT
            review_id
        FROM dbo.olist_order_reviews_dataset
        WHERE review_id IS NOT NULL
        GROUP BY
            review_id
        HAVING COUNT_BIG(*) > 1
    )
    ORDER BY
        review_id,
        order_id;


    /*=========================================================================
    14. Detailed Invalid-Date Sample
    =========================================================================*/

    SELECT TOP (20)
        order_id,
        order_status,
        order_purchase_timestamp,
        order_approved_at,
        order_delivered_carrier_date,
        order_delivered_customer_date,
        order_estimated_delivery_date
    FROM dbo.olist_orders_dataset
    WHERE
        (
            order_approved_at IS NOT NULL
            AND order_purchase_timestamp IS NOT NULL
            AND order_approved_at < order_purchase_timestamp
        )
        OR
        (
            order_delivered_carrier_date IS NOT NULL
            AND order_purchase_timestamp IS NOT NULL
            AND order_delivered_carrier_date < order_purchase_timestamp
        )
        OR
        (
            order_delivered_customer_date IS NOT NULL
            AND order_purchase_timestamp IS NOT NULL
            AND order_delivered_customer_date < order_purchase_timestamp
        )
        OR
        (
            order_delivered_customer_date IS NOT NULL
            AND order_delivered_carrier_date IS NOT NULL
            AND order_delivered_customer_date
                < order_delivered_carrier_date
        )
    ORDER BY
        order_purchase_timestamp;


    /*=========================================================================
    15. All Data-Quality Checks
    =========================================================================*/

    SELECT
        check_id,
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        CASE
            WHEN issue_count = 0 THEN 'PASSED'
            WHEN severity = 'ERROR' THEN 'FAILED'
            ELSE 'REVIEW'
        END AS check_status,
        interpretation
    FROM #quality_checks
    ORDER BY
        CASE severity
            WHEN 'ERROR' THEN 1
            WHEN 'WARNING' THEN 2
            ELSE 3
        END,
        issue_count DESC,
        check_category,
        table_name;


    /*=========================================================================
    16. Flagged Checks Only
    =========================================================================*/

    SELECT
        check_id,
        check_category,
        table_name,
        check_name,
        issue_count,
        severity,
        CASE
            WHEN severity = 'ERROR' THEN 'FAILED'
            ELSE 'REVIEW'
        END AS check_status,
        interpretation
    FROM #quality_checks
    WHERE issue_count > 0
    ORDER BY
        CASE severity
            WHEN 'ERROR' THEN 1
            WHEN 'WARNING' THEN 2
            ELSE 3
        END,
        issue_count DESC,
        check_category,
        table_name;


    /*=========================================================================
    17. Summary by Severity and Status
    =========================================================================*/

    SELECT
        severity,
        CASE
            WHEN issue_count = 0 THEN 'PASSED'
            WHEN severity = 'ERROR' THEN 'FAILED'
            ELSE 'REVIEW'
        END AS check_status,
        COUNT(*) AS number_of_checks,
        SUM(issue_count) AS total_flagged_rows
    FROM #quality_checks
    GROUP BY
        severity,
        CASE
            WHEN issue_count = 0 THEN 'PASSED'
            WHEN severity = 'ERROR' THEN 'FAILED'
            ELSE 'REVIEW'
        END
    ORDER BY
        CASE severity
            WHEN 'ERROR' THEN 1
            WHEN 'WARNING' THEN 2
            ELSE 3
        END,
        check_status;


    /*=========================================================================
    18. Final Assessment
    =========================================================================*/

    DECLARE @failed_error_checks INT;
    DECLARE @warning_checks INT;
    DECLARE @total_error_rows BIGINT;
    DECLARE @total_warning_rows BIGINT;

    SELECT
        @failed_error_checks = COUNT(*),
        @total_error_rows = COALESCE(SUM(issue_count), 0)
    FROM #quality_checks
    WHERE
        severity = 'ERROR'
        AND issue_count > 0;

    SELECT
        @warning_checks = COUNT(*),
        @total_warning_rows = COALESCE(SUM(issue_count), 0)
    FROM #quality_checks
    WHERE
        severity = 'WARNING'
        AND issue_count > 0;

    SELECT
        @failed_error_checks AS failed_error_checks,
        @total_error_rows AS total_error_rows,
        @warning_checks AS warning_checks_requiring_review,
        @total_warning_rows AS total_warning_rows,
        CASE
            WHEN @failed_error_checks = 0
                AND @warning_checks = 0
                THEN 'PASSED'
            WHEN @failed_error_checks = 0
                AND @warning_checks > 0
                THEN 'PASSED WITH REVIEW ITEMS'
            ELSE 'FAILED - INVESTIGATION REQUIRED'
        END AS overall_quality_status;


    /*=========================================================================
    19. Downstream Data-Handling Policy
    =========================================================================*/

    SELECT
        'Commercial order analysis' AS analysis_area,
        'Retain valid commercial orders. Exclude canceled and unavailable orders from commercial KPIs.'
            AS downstream_policy

    UNION ALL

    SELECT
        'Approval-duration analysis',
        'Set invalid negative approval durations to NULL or exclude those records from duration calculations.'

    UNION ALL

    SELECT
        'Delivery-performance analysis',
        'Require non-null and chronologically valid purchase, carrier, customer-delivery, and estimated-delivery timestamps.'

    UNION ALL

    SELECT
        'Review analysis',
        'Aggregate reviews to one row per order before joining to order or item tables.'

    UNION ALL

    SELECT
        'Product-category analysis',
        'Map missing or untranslated product categories to unknown.'

    UNION ALL

    SELECT
        'Machine-learning features',
        'Preserve affected orders but represent invalid or unavailable timing features as missing values.';


    /*=========================================================================
    20. Remove Temporary Table
    =========================================================================*/

    DROP TABLE #quality_checks;

    PRINT '02_data_quality_assessment.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#quality_checks') IS NOT NULL
        DROP TABLE #quality_checks;

    PRINT '02_data_quality_assessment.sql failed.';

    THROW;

END CATCH;