/*
===============================================================================
File: 01_database_validation.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Validate the nine imported Olist source tables before data-quality
    assessment and business analysis.

Prerequisite:
    The nine Olist CSV files must already be imported into dbo tables
    in the OlistDB database.

Important:
    This script is read-only.
    It does not update, delete, or alter source data.
===============================================================================
*/

USE OlistDB;

SET NOCOUNT ON;
SET XACT_ABORT ON;

BEGIN TRY

    /*=========================================================================
    1. Confirm Database Context
    =========================================================================*/

    SELECT
        DB_NAME() AS current_database,
        @@SERVERNAME AS server_name,
        SYSDATETIME() AS validation_timestamp;


    /*=========================================================================
    2. Define Expected Source Tables
    =========================================================================*/

    IF OBJECT_ID('tempdb..#expected_tables') IS NOT NULL
        DROP TABLE #expected_tables;

    CREATE TABLE #expected_tables
    (
        table_name SYSNAME NOT NULL PRIMARY KEY
    );

    INSERT INTO #expected_tables
    (
        table_name
    )
    VALUES
        ('olist_customers_dataset'),
        ('olist_geolocation_dataset'),
        ('olist_order_items_dataset'),
        ('olist_order_payments_dataset'),
        ('olist_order_reviews_dataset'),
        ('olist_orders_dataset'),
        ('olist_products_dataset'),
        ('olist_sellers_dataset'),
        ('product_category_name_translation');


    /*=========================================================================
    3. Validate Source Table Existence
    =========================================================================*/

    SELECT
        e.table_name,
        CASE
            WHEN t.object_id IS NOT NULL THEN 'FOUND'
            ELSE 'MISSING'
        END AS table_status
    FROM #expected_tables AS e
    LEFT JOIN sys.tables AS t
        ON t.name = e.table_name
        AND SCHEMA_NAME(t.schema_id) = 'dbo'
    ORDER BY
        e.table_name;


    /*=========================================================================
    4. Stop Validation if Required Tables Are Missing
    =========================================================================*/

    IF EXISTS
    (
        SELECT
            1
        FROM #expected_tables AS e
        LEFT JOIN sys.tables AS t
            ON t.name = e.table_name
            AND SCHEMA_NAME(t.schema_id) = 'dbo'
        WHERE
            t.object_id IS NULL
    )
    BEGIN
        SELECT
            e.table_name AS missing_table
        FROM #expected_tables AS e
        LEFT JOIN sys.tables AS t
            ON t.name = e.table_name
            AND SCHEMA_NAME(t.schema_id) = 'dbo'
        WHERE
            t.object_id IS NULL
        ORDER BY
            e.table_name;

        THROW 50001,
            'Database validation failed: one or more required source tables are missing.',
            1;
    END;


    /*=========================================================================
    5. Review Source Table Row Counts

    Metadata row counts are used to avoid repeatedly scanning large tables.
    =========================================================================*/

    SELECT
        s.name AS schema_name,
        t.name AS table_name,
        SUM(p.row_count) AS row_count
    FROM sys.tables AS t
    INNER JOIN sys.schemas AS s
        ON s.schema_id = t.schema_id
    INNER JOIN sys.dm_db_partition_stats AS p
        ON p.object_id = t.object_id
        AND p.index_id IN (0, 1)
    INNER JOIN #expected_tables AS e
        ON e.table_name = t.name
    WHERE
        s.name = 'dbo'
    GROUP BY
        s.name,
        t.name
    ORDER BY
        t.name;


    /*=========================================================================
    6. Define Required Source Columns

    This section verifies column availability.
    Data-type quality will be assessed in Part 2.
    =========================================================================*/

    IF OBJECT_ID('tempdb..#expected_columns') IS NOT NULL
        DROP TABLE #expected_columns;

    CREATE TABLE #expected_columns
    (
        table_name SYSNAME NOT NULL,
        column_name SYSNAME NOT NULL,

        CONSTRAINT PK_expected_columns
            PRIMARY KEY
            (
                table_name,
                column_name
            )
    );

    INSERT INTO #expected_columns
    (
        table_name,
        column_name
    )
    VALUES
        /* Customers */
        ('olist_customers_dataset', 'customer_id'),
        ('olist_customers_dataset', 'customer_unique_id'),
        ('olist_customers_dataset', 'customer_zip_code_prefix'),
        ('olist_customers_dataset', 'customer_city'),
        ('olist_customers_dataset', 'customer_state'),

        /* Geolocation */
        ('olist_geolocation_dataset', 'geolocation_zip_code_prefix'),
        ('olist_geolocation_dataset', 'geolocation_lat'),
        ('olist_geolocation_dataset', 'geolocation_lng'),
        ('olist_geolocation_dataset', 'geolocation_city'),
        ('olist_geolocation_dataset', 'geolocation_state'),

        /* Order Items */
        ('olist_order_items_dataset', 'order_id'),
        ('olist_order_items_dataset', 'order_item_id'),
        ('olist_order_items_dataset', 'product_id'),
        ('olist_order_items_dataset', 'seller_id'),
        ('olist_order_items_dataset', 'shipping_limit_date'),
        ('olist_order_items_dataset', 'price'),
        ('olist_order_items_dataset', 'freight_value'),

        /* Payments */
        ('olist_order_payments_dataset', 'order_id'),
        ('olist_order_payments_dataset', 'payment_sequential'),
        ('olist_order_payments_dataset', 'payment_type'),
        ('olist_order_payments_dataset', 'payment_installments'),
        ('olist_order_payments_dataset', 'payment_value'),

        /* Reviews */
        ('olist_order_reviews_dataset', 'review_id'),
        ('olist_order_reviews_dataset', 'order_id'),
        ('olist_order_reviews_dataset', 'review_score'),
        ('olist_order_reviews_dataset', 'review_comment_title'),
        ('olist_order_reviews_dataset', 'review_comment_message'),
        ('olist_order_reviews_dataset', 'review_creation_date'),
        ('olist_order_reviews_dataset', 'review_answer_timestamp'),

        /* Orders */
        ('olist_orders_dataset', 'order_id'),
        ('olist_orders_dataset', 'customer_id'),
        ('olist_orders_dataset', 'order_status'),
        ('olist_orders_dataset', 'order_purchase_timestamp'),
        ('olist_orders_dataset', 'order_approved_at'),
        ('olist_orders_dataset', 'order_delivered_carrier_date'),
        ('olist_orders_dataset', 'order_delivered_customer_date'),
        ('olist_orders_dataset', 'order_estimated_delivery_date'),

        /* Products */
        ('olist_products_dataset', 'product_id'),
        ('olist_products_dataset', 'product_category_name'),
        ('olist_products_dataset', 'product_name_lenght'),
        ('olist_products_dataset', 'product_description_lenght'),
        ('olist_products_dataset', 'product_photos_qty'),
        ('olist_products_dataset', 'product_weight_g'),
        ('olist_products_dataset', 'product_length_cm'),
        ('olist_products_dataset', 'product_height_cm'),
        ('olist_products_dataset', 'product_width_cm'),

        /* Sellers */
        ('olist_sellers_dataset', 'seller_id'),
        ('olist_sellers_dataset', 'seller_zip_code_prefix'),
        ('olist_sellers_dataset', 'seller_city'),
        ('olist_sellers_dataset', 'seller_state'),

        /* Category Translation */
        ('product_category_name_translation', 'product_category_name'),
        ('product_category_name_translation', 'product_category_name_english');


    /*=========================================================================
    7. Validate Required Columns and Review Imported Data Types
    =========================================================================*/

    SELECT
        e.table_name,
        e.column_name,
        CASE
            WHEN c.column_id IS NOT NULL THEN 'FOUND'
            ELSE 'MISSING'
        END AS column_status,
        ty.name AS sql_data_type,
        CASE
            WHEN ty.name IN
            (
                'nvarchar',
                'nchar'
            )
                AND c.max_length > 0
                THEN c.max_length / 2
            ELSE c.max_length
        END AS maximum_length,
        c.precision AS numeric_precision,
        c.scale AS numeric_scale,
        c.is_nullable
    FROM #expected_columns AS e
    LEFT JOIN sys.tables AS t
        ON t.name = e.table_name
        AND SCHEMA_NAME(t.schema_id) = 'dbo'
    LEFT JOIN sys.columns AS c
        ON c.object_id = t.object_id
        AND c.name = e.column_name
    LEFT JOIN sys.types AS ty
        ON ty.user_type_id = c.user_type_id
    ORDER BY
        e.table_name,
        e.column_name;


    /*=========================================================================
    8. Stop Validation if Required Columns Are Missing
    =========================================================================*/

    IF EXISTS
    (
        SELECT
            1
        FROM #expected_columns AS e
        LEFT JOIN sys.tables AS t
            ON t.name = e.table_name
            AND SCHEMA_NAME(t.schema_id) = 'dbo'
        LEFT JOIN sys.columns AS c
            ON c.object_id = t.object_id
            AND c.name = e.column_name
        WHERE
            c.column_id IS NULL
    )
    BEGIN
        SELECT
            e.table_name,
            e.column_name AS missing_column
        FROM #expected_columns AS e
        LEFT JOIN sys.tables AS t
            ON t.name = e.table_name
            AND SCHEMA_NAME(t.schema_id) = 'dbo'
        LEFT JOIN sys.columns AS c
            ON c.object_id = t.object_id
            AND c.name = e.column_name
        WHERE
            c.column_id IS NULL
        ORDER BY
            e.table_name,
            e.column_name;

        THROW 50002,
            'Database validation failed: one or more required source columns are missing.',
            1;
    END;


    /*=========================================================================
    9. Validate Primary Observation Period
    =========================================================================*/

    SELECT
        MIN(order_purchase_timestamp) AS earliest_order_purchase,
        MAX(order_purchase_timestamp) AS latest_order_purchase,
        DATEDIFF
        (
            DAY,
            MIN(order_purchase_timestamp),
            MAX(order_purchase_timestamp)
        ) AS observation_period_days,
        COUNT(*) AS total_orders
    FROM dbo.olist_orders_dataset;


    /*=========================================================================
    10. Review Order Status Distribution
    =========================================================================*/

    SELECT
        order_status,
        COUNT(*) AS order_count,
        CAST
        (
            100.0 * COUNT(*)
            / SUM(COUNT(*)) OVER ()
            AS DECIMAL(10, 2)
        ) AS order_percentage
    FROM dbo.olist_orders_dataset
    GROUP BY
        order_status
    ORDER BY
        order_count DESC;


    /*=========================================================================
    11. Validate Core Identifier Coverage
    =========================================================================*/

    SELECT
        COUNT(*) AS total_customer_rows,
        COUNT(customer_id) AS non_null_customer_ids,
        COUNT(DISTINCT customer_id) AS unique_customer_ids,
        COUNT(DISTINCT customer_unique_id) AS unique_customers
    FROM dbo.olist_customers_dataset;


    SELECT
        COUNT(*) AS total_order_rows,
        COUNT(order_id) AS non_null_order_ids,
        COUNT(DISTINCT order_id) AS unique_order_ids,
        COUNT(DISTINCT customer_id) AS order_customer_ids
    FROM dbo.olist_orders_dataset;


    SELECT
        COUNT(*) AS total_order_item_rows,
        COUNT(DISTINCT order_id) AS orders_with_items,
        COUNT(DISTINCT product_id) AS products_sold,
        COUNT(DISTINCT seller_id) AS active_sellers
    FROM dbo.olist_order_items_dataset;


    SELECT
        COUNT(*) AS total_payment_rows,
        COUNT(DISTINCT order_id) AS orders_with_payments,
        COUNT(DISTINCT payment_type) AS payment_types
    FROM dbo.olist_order_payments_dataset;


    SELECT
        COUNT(*) AS total_review_rows,
        COUNT(DISTINCT review_id) AS unique_review_ids,
        COUNT(DISTINCT order_id) AS orders_with_reviews
    FROM dbo.olist_order_reviews_dataset;


    /*=========================================================================
    12. Review Raw Commercial Value Ranges

    No records are removed in this script.
    Suspicious values will be investigated in Part 2.
    =========================================================================*/

    SELECT
        MIN(price) AS minimum_item_price,
        MAX(price) AS maximum_item_price,
        AVG(CAST(price AS DECIMAL(18, 2))) AS average_item_price,
        MIN(freight_value) AS minimum_freight_value,
        MAX(freight_value) AS maximum_freight_value,
        AVG
        (
            CAST(
                freight_value AS DECIMAL(18, 2)
            )
        ) AS average_freight_value
    FROM dbo.olist_order_items_dataset;


    SELECT
        MIN(payment_value) AS minimum_payment_value,
        MAX(payment_value) AS maximum_payment_value,
        AVG
        (
            CAST(
                payment_value AS DECIMAL(18, 2)
            )
        ) AS average_payment_value,
        MIN(payment_installments) AS minimum_installments,
        MAX(payment_installments) AS maximum_installments
    FROM dbo.olist_order_payments_dataset;


    /*=========================================================================
    13. Review Raw Geographic Coverage
    =========================================================================*/

    SELECT
        COUNT(DISTINCT customer_state) AS customer_states,
        COUNT(DISTINCT customer_city) AS customer_cities,
        COUNT
        (
            DISTINCT customer_zip_code_prefix
        ) AS customer_zip_prefixes
    FROM dbo.olist_customers_dataset;


    SELECT
        COUNT(DISTINCT seller_state) AS seller_states,
        COUNT(DISTINCT seller_city) AS seller_cities,
        COUNT
        (
            DISTINCT seller_zip_code_prefix
        ) AS seller_zip_prefixes
    FROM dbo.olist_sellers_dataset;


    SELECT
        COUNT(DISTINCT geolocation_state) AS geolocation_states,
        COUNT(DISTINCT geolocation_city) AS geolocation_cities,
        COUNT
        (
            DISTINCT geolocation_zip_code_prefix
        ) AS geolocation_zip_prefixes
    FROM dbo.olist_geolocation_dataset;


    /*=========================================================================
    14. Validate Category Translation Table
    =========================================================================*/

    SELECT
        COUNT(*) AS translation_rows,
        COUNT
        (
            DISTINCT product_category_name
        ) AS unique_portuguese_categories,
        COUNT
        (
            DISTINCT product_category_name_english
        ) AS unique_english_categories,
        SUM
        (
            CASE
                WHEN product_category_name IS NULL
                    OR product_category_name_english IS NULL
                    THEN 1
                ELSE 0
            END
        ) AS rows_with_missing_translation
    FROM dbo.product_category_name_translation;


    /*=========================================================================
    15. Final Validation Summary
    =========================================================================*/

    SELECT
        'Source table validation' AS validation_area,
        'PASSED' AS validation_status,
        COUNT(*) AS expected_objects
    FROM #expected_tables

    UNION ALL

    SELECT
        'Required column validation' AS validation_area,
        'PASSED' AS validation_status,
        COUNT(*) AS expected_objects
    FROM #expected_columns;


    /*=========================================================================
    16. Remove Temporary Validation Tables
    =========================================================================*/

    DROP TABLE #expected_columns;
    DROP TABLE #expected_tables;


    PRINT '01_database_validation.sql completed successfully.';

END TRY

BEGIN CATCH

    IF OBJECT_ID('tempdb..#expected_columns') IS NOT NULL
        DROP TABLE #expected_columns;

    IF OBJECT_ID('tempdb..#expected_tables') IS NOT NULL
        DROP TABLE #expected_tables;

    PRINT '01_database_validation.sql failed.';

    THROW;

END CATCH;