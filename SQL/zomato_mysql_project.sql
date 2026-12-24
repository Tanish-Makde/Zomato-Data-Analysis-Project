/* =====================================================================
   ZOMATO RESTAURANT ANALYSIS - MySQL 8.0 project script
   Data: Zomato_Restaurant_Data (9,551 restaurants) + Country-Code (15 countries)

   HOW TO RUN (MySQL Workbench)
   1. Run PART 0 and PART 1 (create database and tables).
   2. Load the two CSV files (PART 2). Easiest for beginners: right-click
      the table in the left panel > Table Data Import Wizard.
   3. Run PART 3 onwards (country map, calendar, views, questions, insights).
   Each query has a BUSINESS QUESTION and a DECISION line so you can explain
   it to the client.
   ===================================================================== */


/* ===================== PART 0 : DATABASE ===================== */
CREATE DATABASE IF NOT EXISTS zomato_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE zomato_db;


/* ===================== PART 1 : TABLES ===================== */
DROP VIEW IF EXISTS vw_restaurant_cuisine;
DROP VIEW IF EXISTS vw_restaurants;
DROP TABLE IF EXISTS calendar_dim;
DROP TABLE IF EXISTS country_map;
DROP TABLE IF EXISTS currency_rates;
DROP TABLE IF EXISTS stg_country_code;
DROP TABLE IF EXISTS restaurants;

CREATE TABLE restaurants (
    restaurant_id        INT PRIMARY KEY,
    restaurant_name      VARCHAR(100),
    country_code         INT,
    city                 VARCHAR(60),
    address              VARCHAR(255),
    locality             VARCHAR(100),
    locality_verbose     VARCHAR(150),
    longitude            DECIMAL(10,6),
    latitude             DECIMAL(10,6),
    cuisines             VARCHAR(150),
    currency             VARCHAR(40),
    has_table_booking    VARCHAR(3),
    has_online_delivery  VARCHAR(3),
    is_delivering_now    VARCHAR(3),
    switch_to_order_menu VARCHAR(3),
    price_range          INT,
    votes                INT,
    average_cost_for_two INT,
    rating               DECIMAL(3,1),
    datekey_opening      VARCHAR(10)
);

CREATE TABLE stg_country_code (
    country_code INT PRIMARY KEY,
    country      VARCHAR(50)
);


/* ===================== PART 2 : LOAD THE CSV FILES =====================
   OPTION A (recommended): Table Data Import Wizard
      Right-click restaurants > Table Data Import Wizard > pick
      zomato_restaurant_data.csv > "Use existing table" > Next > Finish.
      Repeat for stg_country_code with country_code.csv.

   OPTION B: run the two commands below. Change the folder path first and use
   forward slashes. If you get error 3948 or 1290, enable local_infile:
      SET GLOBAL local_infile = 1;
   and in Workbench edit the connection > Advanced > Others, add:
      OPT_LOCAL_INFILE=1
   ===================================================================== */
LOAD DATA LOCAL INFILE 'C:/zomato/zomato_restaurant_data.csv'
INTO TABLE restaurants
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(restaurant_id, restaurant_name, country_code, city, address, locality, locality_verbose,
 longitude, latitude, @cuisines, currency, has_table_booking, has_online_delivery,
 is_delivering_now, switch_to_order_menu, price_range, votes, average_cost_for_two,
 rating, datekey_opening)
SET cuisines = NULLIF(@cuisines, '');

LOAD DATA LOCAL INFILE 'C:/zomato/country_code.csv'
INTO TABLE stg_country_code
CHARACTER SET utf8mb4
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(country_code, country);

/* Quick check: expect 9551 and 15 */
SELECT (SELECT COUNT(*) FROM restaurants) AS restaurant_rows,
       (SELECT COUNT(*) FROM stg_country_code) AS country_rows;


/* ===================== PART 3 : CLEANING =====================
   Three city names arrive garbled from the source file (text encoding).
   The % wildcard matches the broken characters. */
UPDATE restaurants SET city = 'Sao Paulo' WHERE city LIKE 'S%o Paulo';
UPDATE restaurants SET city = 'Brasilia'  WHERE city LIKE 'Bras%lia';
UPDATE restaurants SET city = 'Istanbul'  WHERE city LIKE '%stanbul';


/* ===================== Q1 : COUNTRY MAP TABLE =====================
   currency_rates holds ASSUMED exchange rates (INR per 1 unit of local
   currency). They are not live rates: edit them here and every INR figure
   updates. The source labels the Philippines currency as "Botswana Pula",
   so it is treated as Philippine Peso. Country file spells it "Phillipines". */
CREATE TABLE currency_rates (
    country_code INT PRIMARY KEY,
    currency_name VARCHAR(60),
    inr_per_unit DECIMAL(10,4)
);

INSERT INTO currency_rates (country_code, currency_name, inr_per_unit) VALUES
(1,   'Indian Rupee',        1),
(14,  'Australian Dollar',   52),
(30,  'Brazilian Real',      18),
(37,  'Canadian Dollar',     54),
(94,  'Indonesian Rupiah',   0.0048),
(148, 'New Zealand Dollar',  47),
(162, 'Philippine Peso',     1.3),
(166, 'Qatari Riyal',        19),
(184, 'Singapore Dollar',    52),
(189, 'South African Rand',  5),
(191, 'Sri Lankan Rupee',    0.42),
(208, 'Turkish Lira',        14),
(214, 'UAE Dirham',          19),
(215, 'Pound Sterling',      91),
(216, 'US Dollar',           70);

CREATE TABLE country_map (
    country_code  INT PRIMARY KEY,
    country       VARCHAR(50),
    currency_name VARCHAR(60),
    inr_per_unit  DECIMAL(10,4)
);

INSERT INTO country_map (country_code, country, currency_name, inr_per_unit)
SELECT s.country_code,
       CASE WHEN s.country = 'Phillipines' THEN 'Philippines' ELSE s.country END,
       cr.currency_name,
       cr.inr_per_unit
FROM stg_country_code s
JOIN currency_rates cr ON cr.country_code = s.country_code;

/* BUSINESS QUESTION: which countries are in the data and how many restaurants each?
   DECISION: shows the footprint. Anything with very few restaurants is not
   reliable for country-level conclusions. */
SELECT cm.country_code, cm.country, cm.currency_name, cm.inr_per_unit,
       COUNT(r.restaurant_id) AS restaurants
FROM country_map cm
LEFT JOIN restaurants r ON r.country_code = cm.country_code
GROUP BY cm.country_code, cm.country, cm.currency_name, cm.inr_per_unit
ORDER BY restaurants DESC, cm.country;


/* ===================== Q2 : CALENDAR TABLE =====================
   One row per day from 1 Jan of the first opening year to 31 Dec of the last
   opening year. datekey is stored in the same text format as the source
   (YYYY_M_D) so restaurants join to it directly.
   Weekday number: Monday = 1 ... Sunday = 7.
   Financial year: April = FM1 ... March = FM12.
   Financial quarter: Apr-Jun FQ1, Jul-Sep FQ2, Oct-Dec FQ3, Jan-Mar FQ4. */
CREATE TABLE calendar_dim (
    date_value        DATE PRIMARY KEY,
    datekey           VARCHAR(10),
    year_no           INT,
    month_no          INT,
    month_name        VARCHAR(12),
    quarter_label     VARCHAR(2),
    year_month_label  VARCHAR(8),
    weekday_no        INT,
    weekday_name      VARCHAR(10),
    financial_month   VARCHAR(4),
    financial_quarter VARCHAR(4)
);

SET SESSION cte_max_recursion_depth = 5000;

INSERT INTO calendar_dim
    (date_value, datekey, year_no, month_no, month_name, quarter_label,
     year_month_label, weekday_no, weekday_name, financial_month, financial_quarter)
WITH RECURSIVE bounds AS (
    SELECT STR_TO_DATE(CONCAT(YEAR(MIN(STR_TO_DATE(datekey_opening, '%Y_%m_%d'))), '-01-01'), '%Y-%m-%d') AS start_d,
           STR_TO_DATE(CONCAT(YEAR(MAX(STR_TO_DATE(datekey_opening, '%Y_%m_%d'))), '-12-31'), '%Y-%m-%d') AS end_d
    FROM restaurants
),
dates (d, end_d) AS (
    SELECT start_d, end_d FROM bounds
    UNION ALL
    SELECT ADDDATE(d, 1), end_d FROM dates WHERE d < end_d
)
SELECT d,
       CONCAT(YEAR(d), '_', MONTH(d), '_', DAY(d)),
       YEAR(d),
       MONTH(d),
       MONTHNAME(d),
       CONCAT('Q', QUARTER(d)),
       CONCAT(YEAR(d), '-', SUBSTR(MONTHNAME(d), 1, 3)),
       WEEKDAY(d) + 1,
       DAYNAME(d),
       CONCAT('FM', ((MONTH(d) + 8) % 12) + 1),
       CASE WHEN MONTH(d) IN (4, 5, 6)   THEN 'FQ1'
            WHEN MONTH(d) IN (7, 8, 9)   THEN 'FQ2'
            WHEN MONTH(d) IN (10, 11, 12) THEN 'FQ3'
            ELSE 'FQ4' END
FROM dates;

/* Check: expect 3287 days from 2010-01-01 to 2018-12-31 */
SELECT COUNT(*) AS calendar_days, MIN(date_value) AS first_day, MAX(date_value) AS last_day
FROM calendar_dim;

SELECT * FROM calendar_dim ORDER BY date_value LIMIT 10;


/* ===================== MASTER VIEWS =====================
   vw_restaurants = one clean row per restaurant with country name, opening
   date parts, INR cost, price bucket and rating band. All questions below use it.
   Rating 1.0 is a placeholder (every one has 3 or fewer votes), so
   is_placeholder_rating flags it and averages exclude it. */
CREATE VIEW vw_restaurants AS
SELECT r.restaurant_id,
       r.restaurant_name,
       r.country_code,
       cm.country,
       r.city,
       r.locality,
       r.longitude,
       r.latitude,
       NULLIF(TRIM(r.cuisines), '') AS cuisines,
       r.has_table_booking,
       r.has_online_delivery,
       r.is_delivering_now,
       r.price_range,
       r.votes,
       r.average_cost_for_two,
       r.average_cost_for_two * cm.inr_per_unit AS avg_cost_inr,
       r.rating,
       CASE WHEN r.rating < 1.05 THEN 1 ELSE 0 END AS is_placeholder_rating,
       CASE WHEN r.rating < 1.05 THEN 'Unrated / placeholder (1.0)'
            WHEN r.rating < 3.0  THEN 'Poor (1.1 - 2.9)'
            WHEN r.rating < 3.5  THEN 'Average (3.0 - 3.4)'
            WHEN r.rating < 4.0  THEN 'Good (3.5 - 3.9)'
            WHEN r.rating < 4.5  THEN 'Very Good (4.0 - 4.4)'
            ELSE 'Excellent (4.5 - 5.0)' END AS rating_band,
       CASE WHEN r.average_cost_for_two * cm.inr_per_unit < 250  THEN '0 - 249'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 500  THEN '250 - 499'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 750  THEN '500 - 749'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 1000 THEN '750 - 999'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 1500 THEN '1,000 - 1,499'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 2000 THEN '1,500 - 1,999'
            WHEN r.average_cost_for_two * cm.inr_per_unit < 3000 THEN '2,000 - 2,999'
            ELSE '3,000+' END AS price_bucket,
       cal.date_value AS opening_date,
       cal.year_no    AS opening_year,
       cal.quarter_label AS opening_quarter,
       cal.month_no   AS opening_month_no,
       cal.month_name AS opening_month
FROM restaurants r
JOIN country_map cm  ON cm.country_code = r.country_code
JOIN calendar_dim cal ON cal.datekey = r.datekey_opening;

/* One row per restaurant per cuisine (a restaurant listing 3 cuisines
   appears 3 times). DISTINCT makes sure a restaurant that repeats the same
   cuisine twice in its list is still counted once. Used for the cuisine questions. */
CREATE VIEW vw_restaurant_cuisine AS
WITH RECURSIVE nums (i) AS (
    SELECT 1
    UNION ALL
    SELECT i + 1 FROM nums WHERE i < 10
)
SELECT DISTINCT v.restaurant_id, v.country, v.city, v.rating, v.votes, v.avg_cost_inr,
       v.has_online_delivery, v.has_table_booking, v.is_placeholder_rating,
       TRIM(SUBSTRING_INDEX(SUBSTRING_INDEX(v.cuisines, ',', nums.i), ',', -1)) AS cuisine
FROM vw_restaurants v
JOIN nums ON nums.i <= 1 + LENGTH(v.cuisines) - LENGTH(REPLACE(v.cuisines, ',', ''));

/* Check: expect 9551 rows, matching the Excel workbook */
SELECT COUNT(*) AS rows_in_master_view FROM vw_restaurants;


/* ===================== Q3 : RESTAURANTS BY COUNTRY AND CITY ===================== */

/* 3a. By country.
   BUSINESS QUESTION: where is the restaurant base located?
   DECISION: a base this concentrated means expansion and marketing money should
   be split deliberately between defending the core market and building new ones. */
SELECT country,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total,
       COUNT(DISTINCT city) AS cities
FROM vw_restaurants
GROUP BY country
ORDER BY restaurants DESC, country;

/* 3b. By city (all cities, with share of own country).
   Outside India most cities have exactly 20 restaurants, which suggests the
   data was sampled with a cap, so non-Indian city counts are not real market sizes. */
SELECT country, city,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY country), 2) AS pct_of_country,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY country, city
ORDER BY restaurants DESC, city;


/* ===================== Q4 : OPENINGS BY YEAR, QUARTER, MONTH ===================== */

/* 4a. Year x quarter.
   BUSINESS QUESTION: is the platform adding restaurants faster over time?
   DECISION: a flat line means onboarding is steady but not accelerating, so growth
   needs a new lever (new cities, new restaurant types), not more of the same. */
SELECT opening_year,
       SUM(CASE WHEN opening_quarter = 'Q1' THEN 1 ELSE 0 END) AS q1,
       SUM(CASE WHEN opening_quarter = 'Q2' THEN 1 ELSE 0 END) AS q2,
       SUM(CASE WHEN opening_quarter = 'Q3' THEN 1 ELSE 0 END) AS q3,
       SUM(CASE WHEN opening_quarter = 'Q4' THEN 1 ELSE 0 END) AS q4,
       COUNT(*) AS total
FROM vw_restaurants
GROUP BY opening_year
ORDER BY opening_year;

/* 4b. Year x month */
SELECT opening_year,
       SUM(CASE WHEN opening_month_no = 1  THEN 1 ELSE 0 END) AS jan,
       SUM(CASE WHEN opening_month_no = 2  THEN 1 ELSE 0 END) AS feb,
       SUM(CASE WHEN opening_month_no = 3  THEN 1 ELSE 0 END) AS mar,
       SUM(CASE WHEN opening_month_no = 4  THEN 1 ELSE 0 END) AS apr,
       SUM(CASE WHEN opening_month_no = 5  THEN 1 ELSE 0 END) AS may,
       SUM(CASE WHEN opening_month_no = 6  THEN 1 ELSE 0 END) AS jun,
       SUM(CASE WHEN opening_month_no = 7  THEN 1 ELSE 0 END) AS jul,
       SUM(CASE WHEN opening_month_no = 8  THEN 1 ELSE 0 END) AS aug,
       SUM(CASE WHEN opening_month_no = 9  THEN 1 ELSE 0 END) AS sep,
       SUM(CASE WHEN opening_month_no = 10 THEN 1 ELSE 0 END) AS oct,
       SUM(CASE WHEN opening_month_no = 11 THEN 1 ELSE 0 END) AS nov,
       SUM(CASE WHEN opening_month_no = 12 THEN 1 ELSE 0 END) AS dec_,
       COUNT(*) AS total
FROM vw_restaurants
GROUP BY opening_year
ORDER BY opening_year;

/* 4c. Totals by quarter */
SELECT opening_quarter, COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY opening_quarter
ORDER BY opening_quarter;

/* 4d. Totals by calendar month */
SELECT opening_month_no, opening_month, COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY opening_month_no, opening_month
ORDER BY opening_month_no;


/* ===================== Q5 : RESTAURANTS BY AVERAGE RATING ===================== */

/* 5a. Rating bands.
   BUSINESS QUESTION: how good is the restaurant base as customers see it?
   DECISION: a large unrated group means customers cannot choose well, so
   review-collection campaigns have a direct payoff. */
SELECT rating_band,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY rating_band
ORDER BY MIN(rating);

/* 5b. Exact rating values */
SELECT rating, COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY rating
ORDER BY rating;

/* 5c. Average rating with and without the 1.0 placeholders */
SELECT ROUND(AVG(rating), 2) AS avg_rating_all,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       SUM(is_placeholder_rating) AS placeholder_restaurants,
       ROUND(100.0 * SUM(is_placeholder_rating) / COUNT(*), 2) AS placeholder_pct,
       ROUND(100.0 * SUM(CASE WHEN rating >= 4.0 THEN 1 ELSE 0 END) / COUNT(*), 2) AS pct_rated_4_plus
FROM vw_restaurants;


/* ===================== Q6 : PRICE BUCKETS (cost for two, INR-equivalent) ===================== */

/* 6a. Buckets with share and running total.
   BUSINESS QUESTION: what price points does the restaurant base sit at?
   DECISION: shows which price segments are crowded (compete on value) and which are
   thin (room for premium listings, sponsored placements or partnerships). */
WITH b AS (
    SELECT price_bucket, MIN(avg_cost_inr) AS bucket_floor, COUNT(*) AS restaurants
    FROM vw_restaurants
    GROUP BY price_bucket
)
SELECT price_bucket,
       restaurants,
       ROUND(100.0 * restaurants / SUM(restaurants) OVER (), 2) AS pct_of_total,
       ROUND(100.0 * SUM(restaurants) OVER (ORDER BY bucket_floor) / SUM(restaurants) OVER (), 2) AS cumulative_pct
FROM b
ORDER BY bucket_floor;

/* 6b. Average cost: all countries (converted) vs India (rupees) */
SELECT ROUND(AVG(avg_cost_inr), 0) AS avg_cost_all_inr,
       ROUND(AVG(CASE WHEN country = 'India' THEN average_cost_for_two END), 0) AS avg_cost_india
FROM vw_restaurants;


/* ===================== Q7 : % WITH TABLE BOOKING ===================== */
/* BUSINESS QUESTION: how many restaurants support reservations?
   DECISION: a low share means a reservations product has little to work with, so the
   first job is to onboard the restaurants where booking makes sense (see E5). */
SELECT has_table_booking,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY has_table_booking
ORDER BY has_table_booking DESC;


/* ===================== Q8 : % WITH ONLINE DELIVERY ===================== */
/* BUSINESS QUESTION: how many restaurants can take online orders?
   DECISION: restaurants without delivery are the onboarding pool for a delivery push. */
SELECT has_online_delivery,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct_of_total
FROM vw_restaurants
GROUP BY has_online_delivery
ORDER BY has_online_delivery DESC;

/* Q7 and Q8 by country: delivery appears only for India and UAE in the data,
   so a 0% elsewhere reflects how the data was recorded, not proof that no
   delivery exists there. */
SELECT country,
       COUNT(*) AS restaurants,
       ROUND(100.0 * SUM(CASE WHEN has_table_booking = 'Yes' THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_table_booking,
       ROUND(100.0 * SUM(CASE WHEN has_online_delivery = 'Yes' THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_online_delivery
FROM vw_restaurants
GROUP BY country
ORDER BY restaurants DESC;


/* ===================== Q9 : CUISINES, CITY, RATINGS (data for charts) =====================
   MySQL Workbench has no chart tool. Run each query, then click "Export
   recordset to an external file" (CSV) in the result grid and chart it in
   Excel or Power BI, or use these results in the slides. */

/* 9a. Top 10 cuisines. A restaurant lists several cuisines and counts once under
   each, so the percentages add up to more than 100%.
   BUSINESS QUESTION: which cuisines dominate and how well do they rate?
   DECISION: promote cuisines that rate well but are under-supplied. */
SELECT cuisine,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM vw_restaurants), 2) AS pct_of_all_restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder
FROM vw_restaurant_cuisine
GROUP BY cuisine
ORDER BY restaurants DESC, cuisine
LIMIT 10;

/* 9b. Top 10 cities */
SELECT city,
       COUNT(*) AS restaurants,
       ROUND(100.0 * COUNT(*) / (SELECT COUNT(*) FROM vw_restaurants), 2) AS pct_of_all_restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder
FROM vw_restaurants
GROUP BY city
ORDER BY restaurants DESC, city
LIMIT 10;

/* 9c. Ratings chart data = the 5a query above (rating bands). */


/* =====================================================================
   EXTRA INSIGHTS (the questionnaire says KPIs are not limited to the above)
   ===================================================================== */

/* E1. Market concentration: how much of the base sits in a few cities?
   DECISION: heavy concentration is a risk (one local shock hits most of the
   platform) and an opportunity (deepen services where density is highest). */
WITH c AS (
    SELECT city, COUNT(*) AS n FROM vw_restaurants GROUP BY city
)
SELECT city, n AS restaurants,
       ROUND(100.0 * n / SUM(n) OVER (), 2) AS pct_of_total,
       ROUND(100.0 * SUM(n) OVER (ORDER BY n DESC, city) / SUM(n) OVER (), 2) AS cumulative_pct
FROM c
ORDER BY n DESC, city
LIMIT 10;

/* E1b. Delhi NCR as one region */
SELECT ROUND(100.0 * SUM(CASE WHEN city IN ('New Delhi','Gurgaon','Noida','Faridabad','Ghaziabad') THEN 1 ELSE 0 END) / COUNT(*), 2) AS delhi_ncr_pct_of_total,
       SUM(CASE WHEN city IN ('New Delhi','Gurgaon','Noida','Faridabad','Ghaziabad') THEN 1 ELSE 0 END) AS delhi_ncr_restaurants
FROM vw_restaurants;

/* E2. Country scorecard.
   DECISION: compare quality, engagement and price across markets, but treat
   countries with fewer than 30 restaurants as indicative only. */
SELECT country,
       COUNT(*) AS restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(votes), 0) AS avg_votes,
       ROUND(AVG(avg_cost_inr), 0) AS avg_cost_for_two_inr,
       CASE WHEN COUNT(*) < 30 THEN 'Low sample' ELSE 'OK' END AS sample_flag
FROM vw_restaurants
GROUP BY country
ORDER BY restaurants DESC;

/* E3. Where are the unrated restaurants? (cities with at least 100 restaurants)
   BUSINESS QUESTION: where do customers have the least review information?
   DECISION: target review-prompt campaigns and restaurant outreach at the cities
   with the highest unrated share first. */
SELECT city, country,
       COUNT(*) AS restaurants,
       SUM(is_placeholder_rating) AS unrated,
       ROUND(100.0 * SUM(is_placeholder_rating) / COUNT(*), 1) AS pct_unrated
FROM vw_restaurants
GROUP BY city, country
HAVING COUNT(*) >= 100
ORDER BY pct_unrated DESC;

/* E4. Price vs quality.
   DECISION: if higher price tiers rate higher, premium restaurants are the
   quality anchor and are worth featuring. */
SELECT price_range AS zomato_price_tier,
       COUNT(*) AS restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(avg_cost_inr), 0) AS avg_cost_inr
FROM vw_restaurants
GROUP BY price_range
ORDER BY price_range;

/* E4b. Same view using our INR buckets */
WITH b AS (
    SELECT price_bucket, MIN(avg_cost_inr) AS bucket_floor,
           COUNT(*) AS restaurants,
           AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END) AS avg_rating
    FROM vw_restaurants
    GROUP BY price_bucket
)
SELECT price_bucket, restaurants, ROUND(avg_rating, 2) AS avg_rating_excl_placeholder
FROM b
ORDER BY bucket_floor;

/* E5. Does table booking mark the premium tier? (India only, so currency is the same)
   DECISION: booking restaurants are costlier and slightly better rated, so a
   reservations product should start with premium dining. */
SELECT has_table_booking,
       COUNT(*) AS restaurants,
       ROUND(AVG(average_cost_for_two), 0) AS avg_cost_for_two_inr,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(votes), 0) AS avg_votes
FROM vw_restaurants
WHERE country = 'India'
GROUP BY has_table_booking;

/* E6. Does online delivery change ratings or engagement? (India only)
   DECISION: if ratings are the same with and without delivery, delivery does not
   need to be sold as a quality signal, only as extra reach and revenue. */
SELECT has_online_delivery,
       COUNT(*) AS restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(votes), 0) AS avg_votes,
       ROUND(AVG(average_cost_for_two), 0) AS avg_cost_for_two_inr
FROM vw_restaurants
WHERE country = 'India'
GROUP BY has_online_delivery;

/* E7. Cuisine opportunity: popular is not the same as best rated.
   Cuisines with at least 100 listings, best rated first. rating_vs_overall is the
   gap to the overall average of genuine ratings.
   DECISION: cuisines with high ratings and few listings are the ones to recruit
   more restaurants for and to feature in discovery. */
SELECT cuisine,
       COUNT(*) AS restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END)
             - (SELECT AVG(rating) FROM vw_restaurants WHERE is_placeholder_rating = 0), 2) AS rating_vs_overall,
       ROUND(AVG(votes), 0) AS avg_votes
FROM vw_restaurant_cuisine
GROUP BY cuisine
HAVING COUNT(*) >= 100
ORDER BY avg_rating_excl_placeholder DESC
LIMIT 15;

/* E8. Best-rated localities in India (at least 30 restaurants).
   DECISION: use these areas for "best in the neighbourhood" campaigns and as
   partner-restaurant hubs. */
SELECT locality, city,
       COUNT(*) AS restaurants,
       ROUND(AVG(CASE WHEN is_placeholder_rating = 0 THEN rating END), 2) AS avg_rating_excl_placeholder,
       ROUND(AVG(votes), 0) AS avg_votes
FROM vw_restaurants
WHERE country = 'India'
GROUP BY locality, city
HAVING COUNT(*) >= 30
ORDER BY avg_rating_excl_placeholder DESC, restaurants DESC
LIMIT 10;

/* E9. Hidden gems: good ratings, low price, but little visibility.
   Rated 4.0+, under INR 500 for two (cost of 0 is a data error and is excluded),
   with 10 to 99 votes (so the rating is real but the place is not yet well known).
   DECISION: feature these in "affordable and loved" collections. They are cheap
   to promote and likely to convert. */
SELECT city, COUNT(*) AS hidden_gems
FROM vw_restaurants
WHERE rating >= 4.0 AND average_cost_for_two > 0 AND avg_cost_inr < 500 AND votes BETWEEN 10 AND 99
GROUP BY city
ORDER BY hidden_gems DESC, city
LIMIT 10;

SELECT restaurant_name, city, locality, cuisines, rating, votes, ROUND(avg_cost_inr, 0) AS cost_for_two_inr
FROM vw_restaurants
WHERE rating >= 4.0 AND average_cost_for_two > 0 AND avg_cost_inr < 500 AND votes BETWEEN 10 AND 99
ORDER BY rating DESC, votes DESC, restaurant_name
LIMIT 15;

/* E10. Delivery gap among the best restaurants (India, rated 4.0+).
   DECISION: these are the highest-value restaurants not yet taking online orders:
   the first names on a delivery onboarding call list. */
SELECT city,
       COUNT(*) AS top_rated_restaurants,
       SUM(CASE WHEN has_online_delivery = 'No' THEN 1 ELSE 0 END) AS without_delivery,
       ROUND(100.0 * SUM(CASE WHEN has_online_delivery = 'No' THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_without_delivery
FROM vw_restaurants
WHERE country = 'India' AND rating >= 4.0
GROUP BY city
ORDER BY top_rated_restaurants DESC, city
LIMIT 10;

/* E11. Opening momentum: year-on-year change and monthly seasonality.
   DECISION: a flat trend and no seasonal peak means onboarding teams can be
   staffed evenly through the year. */
WITH y AS (
    SELECT opening_year, COUNT(*) AS openings FROM vw_restaurants GROUP BY opening_year
)
SELECT opening_year, openings,
       openings - LAG(openings) OVER (ORDER BY opening_year) AS change_vs_prev_year,
       ROUND(100.0 * (openings - LAG(openings) OVER (ORDER BY opening_year))
             / LAG(openings) OVER (ORDER BY opening_year), 1) AS pct_change
FROM y
ORDER BY opening_year;

WITH m AS (
    SELECT opening_month_no, opening_month, COUNT(*) AS openings
    FROM vw_restaurants GROUP BY opening_month_no, opening_month
)
SELECT opening_month, openings,
       ROUND(100.0 * openings / AVG(openings) OVER (), 1) AS seasonality_index_100_is_average
FROM m
ORDER BY opening_month_no;

/* E12. Customer engagement by rating band.
   DECISION: if highly rated restaurants attract far more votes, quality
   drives engagement and quality-based ranking is worth investing in. */
SELECT rating_band,
       COUNT(*) AS restaurants,
       ROUND(AVG(votes), 0) AS avg_votes,
       ROUND(100.0 * SUM(CASE WHEN votes < 10 THEN 1 ELSE 0 END) / COUNT(*), 1) AS pct_with_under_10_votes
FROM vw_restaurants
GROUP BY rating_band
ORDER BY MIN(rating);

/* E13. Data quality audit (always show the client what you cleaned).
   DECISION: tells the client which fields need fixing at the source. */
SELECT COUNT(*) AS total_restaurants,
       SUM(CASE WHEN rating < 1.05 THEN 1 ELSE 0 END) AS placeholder_ratings,
       SUM(CASE WHEN average_cost_for_two = 0 THEN 1 ELSE 0 END) AS cost_is_zero,
       SUM(CASE WHEN cuisines IS NULL OR TRIM(cuisines) = '' THEN 1 ELSE 0 END) AS missing_cuisine,
       SUM(CASE WHEN longitude = 0 AND latitude = 0 THEN 1 ELSE 0 END) AS missing_coordinates
FROM restaurants;
