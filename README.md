# Customer Repeat-Purchase Prediction and Retention Analytics

An end-to-end analytics and machine-learning project that uses SQL Server and Python to analyze customer behavior, measure retention, and prioritize customers by their predicted likelihood of purchasing again.

The project combines database validation, customer and revenue analytics, cohort analysis, RFM segmentation, statistical hypothesis testing, leakage-aware feature engineering, and chronological machine-learning evaluation.

---

## Executive Summary

This project analyzes the Olist Brazilian E-commerce dataset to identify customers who are more likely to place another valid commercial order after their first delivered purchase.

The prediction is generated at the delivery timestamp of each customer's first delivered order. The target is whether the customer places another valid commercial order within the following 90 days.

A dummy prevalence baseline and three supervised-learning models were evaluated:

- Logistic Regression
- Random Forest
- XGBoost

Logistic Regression achieved the strongest validation performance and was selected as the final model.

Because repeat purchases are rare, the model is not recommended as a fixed-threshold binary decision system. Instead, customers are ranked by predicted repeat-purchase propensity so that limited marketing resources can be directed toward the highest-scoring segment.

### Final Test Results

| Metric | Result |
|:--|--:|
| Selected model | Logistic Regression |
| Test ROC-AUC | 0.6075 |
| Test PR-AUC | 0.0191 |
| Precision at selected threshold | 0.0199 |
| Recall at selected threshold | 0.1397 |
| F1 score | 0.0349 |
| Lift@10% | 1.544 |
| Recall@10% | 15.44% |
| Customers targeted at Top 10% | 1,106 |
| Future repeat customers captured | 21 |
| Additional identified repeats vs. random targeting | 7.4 |

---

## Business Problem

Marketing resources are limited, so retention campaigns cannot be delivered to every customer with equal priority.

This project addresses that constraint by estimating repeat-purchase propensity after a customer's first delivered order.

The prediction task is defined as:

> Whether a customer places another valid commercial order within 90 days after the delivery of the customer's first delivered order.

A valid commercial order excludes orders with a status of `canceled` or `unavailable`.

The primary objective is not to maximize classification accuracy. It is to rank customers so that campaign capacity can be allocated to those with the highest predicted propensity to purchase again.

---

## Dataset

This project uses the **Olist Brazilian E-commerce Public Dataset**, which contains transactional information from a Brazilian online marketplace.

Nine source datasets were used:

| Dataset | Primary information |
|:--|:--|
| Customers | Customer identifiers and location |
| Orders | Order status and lifecycle timestamps |
| Order Items | Products, sellers, prices, and freight values |
| Order Payments | Payment methods, installments, and payment values |
| Order Reviews | Review scores and review content |
| Products | Product attributes and category identifiers |
| Sellers | Seller identifiers and location |
| Geolocation | ZIP-code-level geographic reference data |
| Category Translation | Portuguese-to-English category names |

The SQL and Python workflows both begin from the original Olist source data. The Python notebooks do not depend on SQL query outputs.

---

## Key Technical Highlights

- Preserved the imported SQL tables as an unchanged raw-source layer.
- Validated source tables, required columns, identifiers, keys, commercial values, timestamps, and relationships before analysis.
- Managed analytical grain explicitly before joining orders, items, payments, reviews, categories, and sellers.
- Used `customer_unique_id` as the persistent customer identifier.
- Defined separate populations for valid commercial behavior and realized delivered-order financial analysis.
- Created censoring-aware repeat-purchase and cohort-retention measures.
- Defined the model prediction timestamp as the first-order delivery timestamp.
- Used only information available by the prediction timestamp.
- Excluded review features from the final model because reviews may be submitted after delivery.
- Preserved temporal order in train, validation, cross-validation, and test evaluation.
- Evaluated an imbalanced target using PR-AUC and Lift rather than relying on accuracy.
- Converted model output into a budget-aware Top-K customer-ranking recommendation.

---

## Project Workflow

### SQL Analytics

The SQL workflow establishes the analytical foundation and produces reusable business reporting outputs.

| Script | Purpose |
|:--|:--|
| `01_database_validation.sql` | Validates database context, expected source tables, required columns, imported data types, observation dates, order statuses, identifiers, value ranges, geography, and category translation coverage. |
| `02_data_quality_assessment.sql` | Audits candidate and composite keys, exact duplicates, required identifiers, referential integrity, numerical business rules, lifecycle timestamps, geographic coordinates, missing values, and category coverage. |
| `03_logical_schema_and_index_design.sql` | Documents table grain and logical relationships and creates reusable indexes for customer, order, item, payment, review, product, seller, and geolocation analysis. |
| `04_customer_behavior_analysis.sql` | Measures order frequency, repeat-customer rate, censoring-aware 90-day repeat purchasing, time to second purchase, monthly new and returning customers, customer geography, and customer lifecycle behavior. |
| `05_revenue_customer_segmentation.sql` | Builds order-level financial measures, reconciles payments, analyzes customer value, revenue concentration, Pareto patterns, value segments, geography, product categories, and monthly trends. |
| `06_cohort_retention_analysis.sql` | Assigns first-purchase cohorts, builds customer-month activity, calculates cohort retention, produces months 0–12 retention matrices, and accounts for right-censoring. |
| `07_rfm_customer_segmentation.sql` | Calculates Recency, Frequency, and Monetary measures from delivered orders, assigns RFM scores and business segments, and profiles high-value and at-risk customers. |
| `08_executive_kpi_dashboard.sql` | Creates six reusable analytics views for order financials, customer value, customer retention, monthly KPIs, product-category performance, and executive KPI reporting. |
| `09_product_delivery_review_insights.sql` | Analyzes delivery timing, review outcomes, freight burden, order-value bands, product categories, seller performance, and monthly customer-experience trends while preserving correct analytical grain. |

### Reusable SQL Views

The executive reporting layer contains:

- `analytics.vw_order_financials`
- `analytics.vw_customer_value`
- `analytics.vw_customer_retention`
- `analytics.vw_monthly_executive_kpis`
- `analytics.vw_product_category_performance`
- `analytics.vw_executive_kpi_summary`

The scripts validate the order, customer, and retention grains after view creation.

### Python Analytics

| Notebook | Purpose |
|:--|:--|
| `01_data_loading.ipynb` | Loads the nine raw datasets and audits shapes, columns, data types, missing values, duplicate rows, key uniqueness, date fields, and referential integrity. |
| `02_data_cleaning.ipynb` | Standardizes columns, text, geography, timestamps, integer fields, and categorical values; removes exact duplicates; validates keys and business rules; creates quality flags; and exports cleaned Parquet files and reports. |
| `03_exploratory_analysis.ipynb` | Analyzes core KPIs, order and revenue trends, customer behavior, geography, product categories, delivery, reviews, payments, freight, and correlations. |
| `04_feature_engineering.ipynb` | Creates order- and customer-level features, defines the post-delivery prediction target, validates temporal availability, excludes leakage fields, and exports modeling datasets and validation reports. |
| `05_statistical_analysis.ipynb` | Tests prespecified hypotheses using nonparametric, correlation, categorical, and proportion-based statistical methods with effect sizes and multiple-testing correction. |
| `06_repeat_purchase_modeling.ipynb` | Trains, tunes, validates, compares, and interprets the baseline and supervised models; evaluates Lift@K, calibration, temporal stability, thresholds, and segment performance; and exports model artifacts. |
| `07_business_recommendations.ipynb` | Consolidates analytical findings and translates model scores into a ranking-based campaign strategy and experimental validation plan. |

---

## Analytical Definitions

Different business questions require different order populations.

### Valid Commercial Orders

Used for customer behavior, repeat purchasing, and cohort retention:

```sql
order_status NOT IN ('canceled', 'unavailable')
```

### Delivered Orders

Used for realized financial value, RFM analysis, delivery analysis, and executive commercial KPIs:

```sql
order_status = 'delivered'
```

### Financial Measures

- **Product GMV:** sum of item prices
- **Freight value:** sum of item freight values
- **Total order value:** product GMV plus freight value
- **Payment value:** sum of recorded payment values

Order items and payments are aggregated independently to one row per order before being joined.

---

## Prediction Design

### Prediction Population

Customers whose first delivered order has an observed delivery timestamp.

### Prediction Timestamp

The timestamp at which the customer's first delivered order reaches the customer.

### Prediction Target

A second valid commercial order placed within 90 days after the prediction timestamp.

### Observation-Window Requirement

Customers are included in the modeling population only when the dataset contains a complete 90-day period after their prediction timestamp.

### Leakage Controls

The final feature set excludes:

- Future-order identifiers
- Future-order timestamps
- Time-to-next-order variables
- Target-construction fields
- Raw identifiers used only for validation
- Review features that may become available after the prediction timestamp

The final modeling dataset contains **73,725 customers** with complete post-delivery observation windows.

---

## Feature Engineering

Features were aggregated to one row per first delivered order before modeling.

Feature groups include:

- Customer state
- Purchase timing
- Product and basket characteristics
- Order value and freight measures
- Seller and category counts
- Payment method and installment behavior
- Order approval time
- Carrier handoff time
- Delivery duration
- Estimated-versus-actual delivery variance
- Late-delivery status

Examples of engineered measures include:

- Total order value
- Freight-to-product ratio
- Freight share of total order value
- Item, seller, product, and category counts
- Multi-item, multi-seller, and multi-category indicators
- Installment-use indicators
- Same-state seller share
- Delivery variance in days
- Late-delivery indicator

---

## Statistical Analysis

Five primary hypotheses were evaluated.

| Research question | Method |
|:--|:--|
| Are late deliveries associated with lower review scores? | One-sided Mann–Whitney U test |
| Is freight burden associated with review score? | Spearman rank correlation |
| Is installment use associated with higher product revenue? | One-sided Mann–Whitney U test |
| Is product category associated with 90-day repeat purchasing? | Chi-square test of independence |
| Is first-order delivery lateness associated with repeat purchasing? | One-sided two-proportion z-test |

The analysis also includes:

- Effect-size estimation
- Holm multiple-testing correction
- Practical-significance interpretation
- A delivered-order sensitivity analysis

These findings are observational associations and are not interpreted as causal effects.

---

## Machine-Learning Pipeline

One dummy baseline and three supervised-learning models were evaluated:

| Model | Role |
|:--|:--|
| Dummy Classifier | Prevalence-based reference |
| Logistic Regression | Interpretable linear model with class-imbalance handling |
| Random Forest | Nonlinear bagging ensemble |
| XGBoost | Nonlinear gradient-boosting model |

### Temporal Validation

The modeling data was divided chronologically into:

- Training period
- Validation period
- Test period

Customers sharing the same prediction timestamp were retained within the same split. Split-boundary checks confirmed that timestamps did not overlap across train, validation, and test sets.

### Hyperparameter Search

Hyperparameter tuning used:

- `RandomizedSearchCV`
- `TimeSeriesSplit(n_splits=3)`
- Average precision as the optimization metric

Model selection was performed using validation-period performance. The test set was reserved for one final evaluation after model selection.

### Evaluation Metrics

Because the positive class is rare, model evaluation emphasized:

- PR-AUC
- ROC-AUC
- Precision
- Recall
- F1 and F2 scores
- Lift@K
- Recall@K
- Brier score and calibration
- Temporal and segment-level performance

---

## Results

### Final Classification Performance

| Metric | Result |
|:--|--:|
| Selected model | Logistic Regression |
| Test ROC-AUC | 0.6075 |
| Test PR-AUC | 0.0191 |
| Brier score | 0.2431 |
| Selected threshold | 0.59 |
| Precision | 0.0199 |
| Recall | 0.1397 |
| F1 score | 0.0349 |
| F2 score | 0.0635 |
| Predicted-positive rate | 8.62% |

Overall discriminative performance remained modest. The model's primary practical use is therefore customer ranking rather than fixed-threshold classification.

### Top-K Campaign Targeting

| Target segment | Customers targeted | Repeats captured | Recall@K | Lift@K |
|:--|--:|--:|--:|--:|
| Top 1% | 111 | 3 | 2.21% | 2.198 |
| Top 5% | 553 | 14 | 10.29% | 2.059 |
| **Top 10%** | **1,106** | **21** | **15.44%** | **1.544** |
| Top 20% | 2,212 | 45 | 33.09% | 1.654 |
| Top 30% | 3,318 | 63 | 46.32% | 1.544 |

At the recommended initial Top-10% campaign size:

- 1,106 customers would be targeted.
- 21 observed future repeat customers were captured.
- Random targeting would be expected to capture approximately 13.6.
- The ranking identified approximately 7.4 additional repeat customers relative to random selection.
- Lift@10% was 1.544.

These results describe historical ranking performance; they do not establish the incremental effect of sending a campaign.

---

## Business Recommendations

### Immediate Application

Use the model as a post-delivery customer-ranking system.

1. Score eligible customers after their first delivered order.
2. Sort customers by predicted repeat-purchase propensity.
3. Select the highest-ranked customers according to available campaign capacity.
4. Begin with the Top-10% segment as an initial operational benchmark.
5. Refresh scores as newly eligible customers enter the population.

The ranking should not be interpreted as a causal estimate of who will respond to marketing. It identifies customers with higher observed repeat-purchase propensity.

### Experimental Validation

Before broad deployment:

1. Randomly divide eligible high-ranked customers into treatment and control groups.
2. Apply the proposed retention campaign only to the treatment group.
3. Measure incremental repeat-purchase outcomes over a prespecified period.
4. Track campaign costs and downstream commercial outcomes.
5. Expand the strategy only if the experiment demonstrates sufficient incremental value.

This separates predictive targeting performance from the causal effect of the marketing intervention.

---

## Limitations

- The repeat-purchase target is highly imbalanced.
- Test-set PR-AUC and threshold-based precision remained low.
- The dataset contains historical marketplace transactions rather than randomized campaign exposure.
- Statistical findings are descriptive or associational, not causal.
- The ranking identifies purchase propensity, not campaign responsiveness.
- Results may not generalize to a different marketplace, customer population, or time period.
- Local Notebook paths must be updated before another user can execute the Python workflow.

---

## Repository Structure

```text
olist-retention-project/
│
├── notebooks/
│   ├── 01_data_loading.ipynb
│   ├── 02_data_cleaning.ipynb
│   ├── 03_exploratory_analysis.ipynb
│   ├── 04_feature_engineering.ipynb
│   ├── 05_statistical_analysis.ipynb
│   ├── 06_repeat_purchase_modeling.ipynb
│   └── 07_business_recommendations.ipynb
│
├── sql/
│   ├── 01_database_validation.sql
│   ├── 02_data_quality_assessment.sql
│   ├── 03_logical_schema_and_index_design.sql
│   ├── 04_customer_behavior_analysis.sql
│   ├── 05_revenue_customer_segmentation.sql
│   ├── 06_cohort_retention_analysis.sql
│   ├── 07_rfm_customer_segmentation.sql
│   ├── 08_executive_kpi_dashboard.sql
│   └── 09_product_delivery_review_insights.sql
│
├── data/
│   ├── feature_data/
│   ├── reports/
│   ├── eda_outputs/
│   ├── statistical_outputs/
│   └── model_outputs/
│
└── README.md

---

## Data Availability

The raw Olist dataset is not included in this repository because of its size.

The original dataset can be downloaded from Kaggle:

https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce

After downloading, place the raw CSV files in the local data directory before running the notebooks.

## Technology Stack

| Area | Technologies |
|:--|:--|
| Database | Microsoft SQL Server |
| Query language | T-SQL |
| Programming | Python |
| Data processing | Pandas, NumPy |
| Visualization | Matplotlib |
| Statistical analysis | SciPy, Statsmodels |
| Machine learning | Scikit-learn, XGBoost |
| Model persistence | Joblib |
| Development environment | Jupyter Notebook |
| Version control | Git and GitHub |

---

## Reproducibility

### Python Workflow

1. Download the Olist source datasets.
2. Place the nine CSV files in the local raw-data folder.
3. Update the path definitions in the first code cell of each Notebook.
4. Run the Notebooks in numerical order:

```text
01_data_loading.ipynb
02_data_cleaning.ipynb
03_exploratory_analysis.ipynb
04_feature_engineering.ipynb
05_statistical_analysis.ipynb
06_repeat_purchase_modeling.ipynb
07_business_recommendations.ipynb
```

Each processing stage exports the data and reports required by later stages.

### SQL Workflow

1. Create the `OlistDB` database.
2. Import the nine source CSV files into the expected `dbo` tables.
3. Execute the SQL scripts in numerical order:

```text
01_database_validation.sql
02_data_quality_assessment.sql
03_logical_schema_and_index_design.sql
04_customer_behavior_analysis.sql
05_revenue_customer_segmentation.sql
06_cohort_retention_analysis.sql
07_rfm_customer_segmentation.sql
08_executive_kpi_dashboard.sql
09_product_delivery_review_insights.sql
```

The validation and analysis scripts preserve the raw imported tables. The executive dashboard script creates objects in the `analytics` schema.

---

## Future Work

Potential extensions include:

- Predicting customer lifetime value
- Modeling time to repeat purchase with survival analysis
- Testing alternative methods for severe class imbalance
- Improving probability calibration
- Incorporating explicit campaign costs and expected value into Top-K selection
- Conducting a randomized retention experiment
- Developing uplift models after treatment and control data becomes available
- Monitoring model and ranking stability on newer customer cohorts

---

## Author

**Jihyeon Lee**

M.S. in Information and Data Science  
University of California, Berkeley

Interests: Data Science, Machine Learning, Product Analytics, and Customer Analytics
