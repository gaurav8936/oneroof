-- One Roof 2.2.0 · the starter SQLite connection's example database (fictitious data). Rebuild:
--   rm -f examples/connectors/desks.sqlite && sqlite3 examples/connectors/desks.sqlite < examples/connectors/desks.sql
CREATE TABLE offices (id TEXT PRIMARY KEY, city TEXT NOT NULL, floors INTEGER NOT NULL);
CREATE TABLE desks (id TEXT PRIMARY KEY, office TEXT NOT NULL REFERENCES offices(id), floor INTEGER NOT NULL, kind TEXT NOT NULL);
CREATE TABLE bookings (id INTEGER PRIMARY KEY, desk TEXT NOT NULL REFERENCES desks(id), day TEXT NOT NULL, person TEXT NOT NULL);
INSERT INTO offices VALUES ('leeds', 'Leeds', 3), ('porto', 'Porto', 2);
INSERT INTO desks VALUES ('L1-01', 'leeds', 1, 'standing'), ('L1-02', 'leeds', 1, 'quiet'), ('L2-07', 'leeds', 2, 'window'),
                         ('P1-03', 'porto', 1, 'quiet'), ('P2-11', 'porto', 2, 'window');
INSERT INTO bookings (desk, day, person) VALUES ('L1-02', '2026-12-14', 'A. Example'), ('P2-11', '2026-12-15', 'B. Example');
