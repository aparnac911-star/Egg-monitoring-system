-- =====================================================================
--  EGG MONITORING SYSTEM  -  DBMS DESIGN (MySQL 8)
--  Normalized to 3NF.  Replaces the single flat `eggs` table.
-- =====================================================================
--  ENTITIES
--    stations        : a physical weighing/measuring point
--    quality_grades  : lookup of OK / Suspect / Damaged
--    measurement_limits : the NORMAL and POSSIBLE ranges (was hard-coded in Python)
--    eggs            : one row per measured egg
--    rejected_readings : readings that failed validation (audit log)
--
--  RELATIONSHIPS
--    stations 1 ---- N eggs
--    quality_grades 1 ---- N eggs
--    stations 1 ---- N rejected_readings
-- =====================================================================

DROP DATABASE IF EXISTS egg_monitoring_v2;
CREATE DATABASE egg_monitoring_v2;
USE egg_monitoring_v2;

-- ---------------------------------------------------------------------
-- 1. STATIONS
-- ---------------------------------------------------------------------
CREATE TABLE stations (
    station_id   VARCHAR(20)  NOT NULL,
    station_name VARCHAR(50)  NOT NULL,
    location     VARCHAR(100),
    installed_on DATE,
    is_active    BOOLEAN      NOT NULL DEFAULT TRUE,
    PRIMARY KEY (station_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 2. QUALITY GRADES (lookup table, replaces the ENUM)
-- ---------------------------------------------------------------------
CREATE TABLE quality_grades (
    quality_id   TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
    grade_name   VARCHAR(10)      NOT NULL,
    description  VARCHAR(100),
    PRIMARY KEY (quality_id),
    UNIQUE KEY uq_grade_name (grade_name)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 3. MEASUREMENT LIMITS (rules live in the database, not in code)
-- ---------------------------------------------------------------------
CREATE TABLE measurement_limits (
    parameter    VARCHAR(10)  NOT NULL,      -- weight_g / length_mm / width_mm
    normal_min   FLOAT        NOT NULL,
    normal_max   FLOAT        NOT NULL,
    possible_min FLOAT        NOT NULL,
    possible_max FLOAT        NOT NULL,
    PRIMARY KEY (parameter),
    CHECK (possible_min <= normal_min AND normal_min < normal_max
           AND normal_max <= possible_max)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 4. EGGS (main fact table)
-- ---------------------------------------------------------------------
CREATE TABLE eggs (
    egg_id       INT UNSIGNED     NOT NULL AUTO_INCREMENT,
    recorded_at  DATETIME         NOT NULL DEFAULT CURRENT_TIMESTAMP,
    weight_g     FLOAT            NOT NULL,
    length_mm    FLOAT            NOT NULL,
    width_mm     FLOAT            NOT NULL,
    quality_id   TINYINT UNSIGNED NOT NULL,
    station_id   VARCHAR(20)      NOT NULL,
    PRIMARY KEY (egg_id),
    CONSTRAINT fk_eggs_quality FOREIGN KEY (quality_id)
        REFERENCES quality_grades (quality_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT fk_eggs_station FOREIGN KEY (station_id)
        REFERENCES stations (station_id)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT chk_weight CHECK (weight_g  BETWEEN 20 AND 120),
    CONSTRAINT chk_length CHECK (length_mm BETWEEN 30 AND 80),
    CONSTRAINT chk_width  CHECK (width_mm  BETWEEN 25 AND 60),
    INDEX idx_recorded_at (recorded_at),
    INDEX idx_station     (station_id),
    INDEX idx_quality     (quality_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 5. REJECTED READINGS (audit trail of typing mistakes / sensor faults)
-- ---------------------------------------------------------------------
CREATE TABLE rejected_readings (
    reject_id    INT UNSIGNED NOT NULL AUTO_INCREMENT,
    rejected_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    station_id   VARCHAR(20)  NOT NULL,
    raw_weight   VARCHAR(20),
    raw_length   VARCHAR(20),
    raw_width    VARCHAR(20),
    reason       VARCHAR(200) NOT NULL,
    PRIMARY KEY (reject_id),
    CONSTRAINT fk_reject_station FOREIGN KEY (station_id)
        REFERENCES stations (station_id)
        ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB;

-- =====================================================================
--  TRIGGER: auto-grade an egg as 'Suspect' when it is outside NORMAL
--  (same rule as check_reading() in egg_model.py). A manually chosen
--  'Damaged' or 'Suspect' is never downgraded.
-- =====================================================================
DELIMITER //
CREATE TRIGGER trg_eggs_autograde
BEFORE INSERT ON eggs
FOR EACH ROW
BEGIN
    DECLARE v_ok_id      TINYINT UNSIGNED;
    DECLARE v_suspect_id TINYINT UNSIGNED;
    DECLARE v_outside    INT DEFAULT 0;

    SELECT quality_id INTO v_ok_id      FROM quality_grades WHERE grade_name = 'OK';
    SELECT quality_id INTO v_suspect_id FROM quality_grades WHERE grade_name = 'Suspect';

    SELECT COUNT(*) INTO v_outside
    FROM measurement_limits
    WHERE (parameter = 'weight_g'  AND (NEW.weight_g  < normal_min OR NEW.weight_g  > normal_max))
       OR (parameter = 'length_mm' AND (NEW.length_mm < normal_min OR NEW.length_mm > normal_max))
       OR (parameter = 'width_mm'  AND (NEW.width_mm  < normal_min OR NEW.width_mm  > normal_max));

    IF NEW.quality_id = v_ok_id AND v_outside > 0 THEN
        SET NEW.quality_id = v_suspect_id;
    END IF;
END//
DELIMITER ;

-- =====================================================================
--  SEED DATA
-- =====================================================================
INSERT INTO stations (station_id, station_name, location, installed_on) VALUES
    ('STATION_01', 'Conveyor A', 'Storage room, line 1', '2026-09-01'),
    ('STATION_02', 'Conveyor B', 'Storage room, line 2', '2026-09-01');

INSERT INTO quality_grades (grade_name, description) VALUES
    ('OK',      'Within normal size and weight'),
    ('Suspect', 'Outside the normal range, needs a manual check'),
    ('Damaged', 'Cracked or broken egg');

INSERT INTO measurement_limits
    (parameter, normal_min, normal_max, possible_min, possible_max) VALUES
    ('weight_g',  40, 75,  20, 120),
    ('length_mm', 48, 64,  30,  80),
    ('width_mm',  36, 48,  25,  60);

-- Sample eggs (the 3rd and 6th are outside NORMAL, so the trigger marks them Suspect;
-- the 5th is Damaged by manual choice)
INSERT INTO eggs (recorded_at, weight_g, length_mm, width_mm, quality_id, station_id) VALUES
    ('2026-11-20 08:15:00', 58.4, 56.2, 42.1, 1, 'STATION_01'),
    ('2026-11-20 08:42:00', 61.0, 57.5, 43.0, 1, 'STATION_01'),
    ('2026-11-20 09:05:00', 38.2, 50.1, 37.0, 1, 'STATION_02'),
    ('2026-11-21 08:20:00', 66.7, 58.9, 44.2, 1, 'STATION_02'),
    ('2026-11-21 10:10:00', 55.3, 55.0, 41.5, 3, 'STATION_01'),
    ('2026-11-21 10:45:00', 79.0, 62.0, 46.0, 1, 'STATION_01'),
    ('2026-11-22 09:30:00', 52.8, 54.4, 40.9, 1, 'STATION_02');

INSERT INTO rejected_readings (station_id, raw_weight, raw_length, raw_width, reason) VALUES
    ('STATION_01', '580', '56', '42', 'weight_g = 580.0 is not possible for an egg (expected 20 to 120)');

-- =====================================================================
--  VIEWS  (the 4 reports from egg_model.py, now reusable by the dashboard)
-- =====================================================================
CREATE VIEW v_eggs_detail AS
SELECT e.egg_id, e.recorded_at, e.weight_g, e.length_mm, e.width_mm,
       g.grade_name AS quality, s.station_id, s.station_name
FROM eggs e
JOIN quality_grades g ON g.quality_id = e.quality_id
JOIN stations s       ON s.station_id = e.station_id;

CREATE VIEW v_daily_production AS
SELECT DATE(recorded_at) AS day, COUNT(*) AS total_eggs
FROM eggs GROUP BY DATE(recorded_at);

CREATE VIEW v_station_averages AS
SELECT s.station_id, s.station_name, COUNT(*) AS eggs,
       ROUND(AVG(e.weight_g), 2)  AS avg_weight_g,
       ROUND(AVG(e.length_mm), 2) AS avg_length_mm,
       ROUND(AVG(e.width_mm), 2)  AS avg_width_mm
FROM eggs e JOIN stations s ON s.station_id = e.station_id
GROUP BY s.station_id, s.station_name;

CREATE VIEW v_quality_breakdown AS
SELECT g.grade_name AS quality, COUNT(e.egg_id) AS total,
       ROUND(100 * COUNT(e.egg_id) / (SELECT COUNT(*) FROM eggs), 2) AS percent
FROM quality_grades g
LEFT JOIN eggs e ON e.quality_id = g.quality_id
GROUP BY g.grade_name;

CREATE VIEW v_peak_hours AS
SELECT HOUR(recorded_at) AS hour_of_day, COUNT(*) AS eggs_collected
FROM eggs GROUP BY HOUR(recorded_at);

-- =====================================================================
--  EXAMPLE QUERIES FOR THE REPORT / VIVA
-- =====================================================================
-- Q1: all eggs with grade and station (JOIN)
SELECT * FROM v_eggs_detail ORDER BY recorded_at;

-- Q2: daily production
SELECT * FROM v_daily_production ORDER BY day DESC;

-- Q3: average size per station
SELECT * FROM v_station_averages;

-- Q4: quality breakdown
SELECT * FROM v_quality_breakdown;

-- Q5: peak collection hours
SELECT * FROM v_peak_hours ORDER BY eggs_collected DESC;

-- Q6: stations that produced more than 3 eggs (GROUP BY + HAVING)
SELECT station_id, COUNT(*) AS eggs FROM eggs GROUP BY station_id HAVING COUNT(*) > 3;

-- Q7: eggs heavier than the overall average (sub-query)
SELECT egg_id, weight_g FROM eggs WHERE weight_g > (SELECT AVG(weight_g) FROM eggs);

-- Q8: stations that have never produced a Damaged egg (NOT EXISTS)
SELECT s.station_id FROM stations s
WHERE NOT EXISTS (
    SELECT 1 FROM eggs e JOIN quality_grades g ON g.quality_id = e.quality_id
    WHERE e.station_id = s.station_id AND g.grade_name = 'Damaged');

-- =====================================================================
--  MIGRATION: copy data from your OLD flat table (database egg_monitoring)
--  Run this only if you already have real eggs saved there.
-- =====================================================================
-- INSERT IGNORE INTO stations (station_id, station_name)
--     SELECT DISTINCT station_id, station_id FROM egg_monitoring.eggs;
--
-- INSERT INTO eggs (recorded_at, weight_g, length_mm, width_mm, quality_id, station_id)
-- SELECT o.`timestamp`, o.weight_g, o.length_mm, o.width_mm, g.quality_id, o.station_id
-- FROM egg_monitoring.eggs o
-- JOIN quality_grades g ON g.grade_name = o.quality;
