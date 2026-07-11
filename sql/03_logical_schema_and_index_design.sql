/*
===============================================================================
File: 03_logical_schema_and_index_design.sql
Project: Olist E-Commerce Customer Retention Analytics
Database: Microsoft SQL Server

Purpose:
    Document the logical relational model and create reusable indexes for
    downstream customer, order, product, delivery, and retention analysis.

Design principles:
    - Preserve the imported dbo tables as the raw source layer.
    - Do not delete, update, or transform raw records.
    - Use validated candidate keys to create unique indexes.
    - Do not force review_id uniqueness because duplicate review IDs exist.
    - Create indexes only when they do not already exist.
    - Support common joins, customer-history analysis, time-series analysis,
      cohort analysis, and product/seller aggregation.

Prerequisite:
    01_database_validation.sql and 02_data_quality_assessment.sql must
    complete successfully before this script is executed.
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
        SYSDATETIME() AS design_timestamp;


    /*=========================================================================
    2. Document Table Grain

    Grain defines what one row represents in each table.
    =========================================================================*/

    SELECT
        table_name,
        table_grain,
        logical_key,
        modeling_role
    FROM
    (
        VALUES
            (
                'olist_customers_dataset',
                'One row per transactional customer_id',
                'customer_id',
                'Maps order-level customer IDs to persistent customer_unique_id'
            ),
            (
                'olist_orders_dataset',
                'One row per order',
                'order_id',
                'Order lifecycle, status, customer, and purchase timestamps'
            ),
            (
                'olist_order_items_dataset',
                'One row per item sequence within an order',
                'order_id + order_item_id',
                'Product, seller, price, and freight information'
            ),
            (
                'olist_order_payments_dataset',
                'One row per payment sequence within an order',
                'order_id + payment_sequential',
                'Payment method, installments, and payment value'
            ),
            (
                'olist_order_reviews_dataset',
                'One row per source review record',
                'No enforced standalone key',
                'Review records must be aggregated to order_id before broad joins'
            ),
            (
                'olist_products_dataset',
                'One row per product',
                'product_id',
                'Product category and physical characteristics'
            ),
            (
                'olist_sellers_dataset',
                'One row per seller',
                'seller_id',
                'Seller geography'
            ),
            (
                'product_category_name_translation',
                'One row per Portuguese product category',
                'product_category_name',
                'Portuguese-to-English category lookup'
            ),
            (
                'olist_geolocation_dataset',
                'One row per source geolocation observation',
                'No unique row key',
                'ZIP-prefix geographic reference with repeated observations'
            )
    ) AS grain_definition
    (
        table_name,
        table_grain,
        logical_key,
        modeling_role
    )
    ORDER BY
        table_name;


    /*=========================================================================
    3. Document Logical Relationships
    =========================================================================*/

    SELECT
        relationship_name,
        parent_table,
        parent_column,
        child_table,
        child_column,
        relationship_type,
        implementation_note
    FROM
    (
        VALUES
            (
                'Customer to orders',
                'olist_customers_dataset',
                'customer_id',
                'olist_orders_dataset',
                'customer_id',
                'One-to-many',
                'A customer_id represents one order-level customer record'
            ),
            (
                'Order to items',
                'olist_orders_dataset',
                'order_id',
                'olist_order_items_dataset',
                'order_id',
                'One-to-many',
                'Aggregate items to order grain before joining to other one-to-many tables'
            ),
            (
                'Order to payments',
                'olist_orders_dataset',
                'order_id',
                'olist_order_payments_dataset',
                'order_id',
                'One-to-many',
                'Aggregate payments to order grain before joining to items or reviews'
            ),
            (
                'Order to reviews',
                'olist_orders_dataset',
                'order_id',
                'olist_order_reviews_dataset',
                'order_id',
                'One-to-many in source data',
                'Aggregate review records to order grain before analysis'
            ),
            (
                'Product to order items',
                'olist_products_dataset',
                'product_id',
                'olist_order_items_dataset',
                'product_id',
                'One-to-many',
                'Each item references one product'
            ),
            (
                'Seller to order items',
                'olist_sellers_dataset',
                'seller_id',
                'olist_order_items_dataset',
                'seller_id',
                'One-to-many',
                'Each item references one seller'
            ),
            (
                'Category translation to products',
                'product_category_name_translation',
                'product_category_name',
                'olist_products_dataset',
                'product_category_name',
                'One-to-many',
                'Missing or unmatched categories are labeled unknown downstream'
            ),
            (
                'Persistent customer identity',
                'olist_customers_dataset',
                'customer_unique_id',
                'olist_customers_dataset',
                'customer_id',
                'One-to-many mapping',
                'Use customer_unique_id for repeat-purchase and retention analysis'
            )
    ) AS logical_relationships
    (
        relationship_name,
        parent_table,
        parent_column,
        child_table,
        child_column,
        relationship_type,
        implementation_note
    )
    ORDER BY
        relationship_name;


    /*=========================================================================
    4. Create Unique Indexes for Validated Candidate Keys
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_customers_customer_id'
            AND object_id = OBJECT_ID(
                'dbo.olist_customers_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_customers_customer_id
            ON dbo.olist_customers_dataset
            (
                customer_id
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_orders_order_id'
            AND object_id = OBJECT_ID(
                'dbo.olist_orders_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_orders_order_id
            ON dbo.olist_orders_dataset
            (
                order_id
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_order_items_order_item'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_items_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_order_items_order_item
            ON dbo.olist_order_items_dataset
            (
                order_id,
                order_item_id
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_payments_order_sequence'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_payments_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_payments_order_sequence
            ON dbo.olist_order_payments_dataset
            (
                order_id,
                payment_sequential
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_products_product_id'
            AND object_id = OBJECT_ID(
                'dbo.olist_products_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_products_product_id
            ON dbo.olist_products_dataset
            (
                product_id
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_sellers_seller_id'
            AND object_id = OBJECT_ID(
                'dbo.olist_sellers_dataset'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_sellers_seller_id
            ON dbo.olist_sellers_dataset
            (
                seller_id
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'UX_translation_category'
            AND object_id = OBJECT_ID(
                'dbo.product_category_name_translation'
            )
    )
    BEGIN
        CREATE UNIQUE INDEX UX_translation_category
            ON dbo.product_category_name_translation
            (
                product_category_name
            );
    END;


    /*=========================================================================
    5. Create Customer Analysis Indexes
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_customers_unique_customer'
            AND object_id = OBJECT_ID(
                'dbo.olist_customers_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_customers_unique_customer
            ON dbo.olist_customers_dataset
            (
                customer_unique_id
            )
            INCLUDE
            (
                customer_id,
                customer_state,
                customer_city,
                customer_zip_code_prefix
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_customers_state'
            AND object_id = OBJECT_ID(
                'dbo.olist_customers_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_customers_state
            ON dbo.olist_customers_dataset
            (
                customer_state
            )
            INCLUDE
            (
                customer_id,
                customer_unique_id,
                customer_city
            );
    END;


    /*=========================================================================
    6. Create Order Analysis Indexes
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_orders_customer_purchase'
            AND object_id = OBJECT_ID(
                'dbo.olist_orders_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_orders_customer_purchase
            ON dbo.olist_orders_dataset
            (
                customer_id,
                order_purchase_timestamp
            )
            INCLUDE
            (
                order_id,
                order_status,
                order_approved_at,
                order_delivered_carrier_date,
                order_delivered_customer_date,
                order_estimated_delivery_date
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_orders_purchase_timestamp'
            AND object_id = OBJECT_ID(
                'dbo.olist_orders_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_orders_purchase_timestamp
            ON dbo.olist_orders_dataset
            (
                order_purchase_timestamp
            )
            INCLUDE
            (
                order_id,
                customer_id,
                order_status
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_orders_status_purchase'
            AND object_id = OBJECT_ID(
                'dbo.olist_orders_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_orders_status_purchase
            ON dbo.olist_orders_dataset
            (
                order_status,
                order_purchase_timestamp
            )
            INCLUDE
            (
                order_id,
                customer_id,
                order_delivered_customer_date,
                order_estimated_delivery_date
            );
    END;


    /*=========================================================================
    7. Create Order-Item Analysis Indexes
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_order_items_order'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_items_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_order_items_order
            ON dbo.olist_order_items_dataset
            (
                order_id
            )
            INCLUDE
            (
                order_item_id,
                product_id,
                seller_id,
                price,
                freight_value,
                shipping_limit_date
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_order_items_product'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_items_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_order_items_product
            ON dbo.olist_order_items_dataset
            (
                product_id
            )
            INCLUDE
            (
                order_id,
                seller_id,
                price,
                freight_value
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_order_items_seller'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_items_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_order_items_seller
            ON dbo.olist_order_items_dataset
            (
                seller_id
            )
            INCLUDE
            (
                order_id,
                product_id,
                price,
                freight_value
            );
    END;


    /*=========================================================================
    8. Create Payment Analysis Index
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_payments_order'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_payments_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_payments_order
            ON dbo.olist_order_payments_dataset
            (
                order_id
            )
            INCLUDE
            (
                payment_sequential,
                payment_type,
                payment_installments,
                payment_value
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_payments_type'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_payments_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_payments_type
            ON dbo.olist_order_payments_dataset
            (
                payment_type
            )
            INCLUDE
            (
                order_id,
                payment_installments,
                payment_value
            );
    END;


    /*=========================================================================
    9. Create Review Analysis Indexes

    A unique review_id index is intentionally not created because Part 2
    identified duplicate review IDs.
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_reviews_order'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_reviews_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_reviews_order
            ON dbo.olist_order_reviews_dataset
            (
                order_id
            )
            INCLUDE
            (
                review_id,
                review_score,
                review_creation_date,
                review_answer_timestamp
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_reviews_review_id'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_reviews_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_reviews_review_id
            ON dbo.olist_order_reviews_dataset
            (
                review_id
            )
            INCLUDE
            (
                order_id,
                review_score
            );
    END;


    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_reviews_score'
            AND object_id = OBJECT_ID(
                'dbo.olist_order_reviews_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_reviews_score
            ON dbo.olist_order_reviews_dataset
            (
                review_score
            )
            INCLUDE
            (
                order_id,
                review_id,
                review_creation_date
            );
    END;


    /*=========================================================================
    10. Create Product and Category Indexes
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_products_category'
            AND object_id = OBJECT_ID(
                'dbo.olist_products_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_products_category
            ON dbo.olist_products_dataset
            (
                product_category_name
            )
            INCLUDE
            (
                product_id,
                product_weight_g,
                product_length_cm,
                product_height_cm,
                product_width_cm
            );
    END;


    /*=========================================================================
    11. Create Seller Analysis Index
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_sellers_state'
            AND object_id = OBJECT_ID(
                'dbo.olist_sellers_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_sellers_state
            ON dbo.olist_sellers_dataset
            (
                seller_state
            )
            INCLUDE
            (
                seller_id,
                seller_city,
                seller_zip_code_prefix
            );
    END;


    /*=========================================================================
    12. Create Geolocation Lookup Index

    Geolocation contains repeated ZIP-prefix observations, so this index is
    intentionally non-unique.
    =========================================================================*/

    IF NOT EXISTS
    (
        SELECT 1
        FROM sys.indexes
        WHERE
            name = 'IX_geolocation_zip_prefix'
            AND object_id = OBJECT_ID(
                'dbo.olist_geolocation_dataset'
            )
    )
    BEGIN
        CREATE INDEX IX_geolocation_zip_prefix
            ON dbo.olist_geolocation_dataset
            (
                geolocation_zip_code_prefix
            )
            INCLUDE
            (
                geolocation_lat,
                geolocation_lng,
                geolocation_city,
                geolocation_state
            );
    END;


    /*=========================================================================
    13. Review Created Indexes
    =========================================================================*/

    SELECT
        s.name AS schema_name,
        t.name AS table_name,
        i.name AS index_name,
        i.type_desc AS index_type,
        i.is_unique,
        i.is_primary_key,
        i.is_disabled
    FROM sys.indexes AS i
    INNER JOIN sys.tables AS t
        ON t.object_id = i.object_id
    INNER JOIN sys.schemas AS s
        ON s.schema_id = t.schema_id
    WHERE
        s.name = 'dbo'
        AND t.name IN
        (
            'olist_customers_dataset',
            'olist_geolocation_dataset',
            'olist_order_items_dataset',
            'olist_order_payments_dataset',
            'olist_order_reviews_dataset',
            'olist_orders_dataset',
            'olist_products_dataset',
            'olist_sellers_dataset',
            'product_category_name_translation'
        )
        AND i.index_id > 0
    ORDER BY
        t.name,
        i.is_unique DESC,
        i.name;


    /*=========================================================================
    14. Review Indexed Key Columns
    =========================================================================*/

    SELECT
        t.name AS table_name,
        i.name AS index_name,
        c.name AS column_name,
        ic.key_ordinal,
        ic.is_included_column
    FROM sys.indexes AS i
    INNER JOIN sys.index_columns AS ic
        ON ic.object_id = i.object_id
        AND ic.index_id = i.index_id
    INNER JOIN sys.columns AS c
        ON c.object_id = ic.object_id
        AND c.column_id = ic.column_id
    INNER JOIN sys.tables AS t
        ON t.object_id = i.object_id
    INNER JOIN sys.schemas AS s
        ON s.schema_id = t.schema_id
    WHERE
        s.name = 'dbo'
        AND t.name IN
        (
            'olist_customers_dataset',
            'olist_geolocation_dataset',
            'olist_order_items_dataset',
            'olist_order_payments_dataset',
            'olist_order_reviews_dataset',
            'olist_orders_dataset',
            'olist_products_dataset',
            'olist_sellers_dataset',
            'product_category_name_translation'
        )
        AND i.index_id > 0
    ORDER BY
        t.name,
        i.name,
        ic.is_included_column,
        ic.key_ordinal,
        c.column_id;


    /*=========================================================================
    15. Index Design Summary
    =========================================================================*/

    SELECT
        COUNT(DISTINCT i.object_id) AS indexed_tables,
        COUNT(*) AS total_indexes,
        SUM
        (
            CASE
                WHEN i.is_unique = 1 THEN 1
                ELSE 0
            END
        ) AS unique_indexes,
        SUM
        (
            CASE
                WHEN i.is_unique = 0 THEN 1
                ELSE 0
            END
        ) AS non_unique_indexes
    FROM sys.indexes AS i
    INNER JOIN sys.tables AS t
        ON t.object_id = i.object_id
    INNER JOIN sys.schemas AS s
        ON s.schema_id = t.schema_id
    WHERE
        s.name = 'dbo'
        AND t.name IN
        (
            'olist_customers_dataset',
            'olist_geolocation_dataset',
            'olist_order_items_dataset',
            'olist_order_payments_dataset',
            'olist_order_reviews_dataset',
            'olist_orders_dataset',
            'olist_products_dataset',
            'olist_sellers_dataset',
            'product_category_name_translation'
        )
        AND i.index_id > 0;


    PRINT '03_logical_schema_and_index_design.sql completed successfully.';

END TRY

BEGIN CATCH

    PRINT '03_logical_schema_and_index_design.sql failed.';

    THROW;

END CATCH;