package main

// domainSQL is migration 5, `domain` (F3, plan section 3). It empties the tables that hold
// users and what hangs on them, drops every domain table of migration 1 (children first) and
// creates the tables of the plan. The data is synthetic and the seed regenerates it; with no
// users left, --demo seeds again on the next start. Later migrations only add.
const domainSQL = `
DELETE FROM sessions;
DELETE FROM preferences;
DELETE FROM user_depots;
DELETE FROM notifications;
DELETE FROM saved_views;
DELETE FROM idempotency;
DELETE FROM audit_log;
DELETE FROM users;
DELETE FROM meta;
DROP TABLE pod_files;
DROP TABLE exceptions;
DROP TABLE stops;
DROP TABLE shifts;
DROP TABLE maintenance;
DROP TABLE routes;
DROP TABLE orders;
DROP TABLE vehicles;
DROP TABLE drivers;
DROP TABLE depots;

CREATE TABLE depots(
  id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL, city TEXT NOT NULL,
  opens_min INTEGER NOT NULL DEFAULT 300, closes_min INTEGER NOT NULL DEFAULT 1320,
  cutoff_min INTEGER NOT NULL DEFAULT 900, loading_bays INTEGER NOT NULL DEFAULT 2,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE TABLE areas(
  id INTEGER PRIMARY KEY, depot_id INTEGER NOT NULL REFERENCES depots(id), code TEXT NOT NULL, name TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('urban','regional')), postal_from TEXT NOT NULL, postal_to TEXT NOT NULL,
  cx_m INTEGER NOT NULL, cy_m INTEGER NOT NULL, radius_m INTEGER NOT NULL, residential INTEGER NOT NULL DEFAULT 0,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX areas_depot ON areas(depot_id);
CREATE TABLE customers(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, name TEXT NOT NULL, org_no TEXT NOT NULL DEFAULT '',
  segment TEXT NOT NULL, contact TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '', email TEXT NOT NULL DEFAULT '',
  service_class TEXT NOT NULL DEFAULT 'standard', invoice_ref TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX customers_name ON customers(name);
CREATE INDEX customers_active_name ON customers(active, name);
CREATE TABLE addresses(
  id INTEGER PRIMARY KEY, customer_id INTEGER NOT NULL REFERENCES customers(id), kind TEXT NOT NULL CHECK(kind IN ('site','recipient')),
  label TEXT NOT NULL DEFAULT '', street TEXT NOT NULL, postal_code TEXT NOT NULL, city TEXT NOT NULL,
  depot_id INTEGER NOT NULL REFERENCES depots(id), area_id INTEGER NOT NULL REFERENCES areas(id),
  x_m INTEGER NOT NULL, y_m INTEGER NOT NULL, service_min INTEGER, access_note TEXT NOT NULL DEFAULT '',
  active INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX addresses_customer ON addresses(customer_id, kind);
CREATE INDEX addresses_depot_area ON addresses(depot_id, area_id);
CREATE INDEX addresses_street ON addresses(customer_id, postal_code, street);
CREATE TABLE drivers(
  id INTEGER PRIMARY KEY, employee_no TEXT NOT NULL UNIQUE, name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '',
  depot_id INTEGER NOT NULL REFERENCES depots(id), licence TEXT NOT NULL, licence_expires_on TEXT NOT NULL,
  cold_chain INTEGER NOT NULL DEFAULT 0, contract_min_week INTEGER NOT NULL DEFAULT 2250, hourly_minor INTEGER NOT NULL DEFAULT 0,
  active INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX drivers_depot_active ON drivers(depot_id, active);
CREATE INDEX drivers_name ON drivers(name);
CREATE TABLE driver_absences(
  id INTEGER PRIMARY KEY, driver_id INTEGER NOT NULL REFERENCES drivers(id), from_on TEXT NOT NULL, to_on TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('vacation','sick','training')), note TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX absences_driver ON driver_absences(driver_id, from_on);
CREATE INDEX absences_from ON driver_absences(from_on);
CREATE TABLE vehicles(
  id INTEGER PRIMARY KEY, plate TEXT NOT NULL UNIQUE, depot_id INTEGER NOT NULL REFERENCES depots(id),
  kind TEXT NOT NULL CHECK(kind IN ('cargo_bike','van','electric_van','box_truck','truck','reefer_van','reefer_truck')),
  model TEXT NOT NULL DEFAULT '', capacity_g INTEGER NOT NULL, capacity_l INTEGER NOT NULL, min_licence TEXT NOT NULL DEFAULT 'B',
  cooled INTEGER NOT NULL DEFAULT 0, regulated INTEGER NOT NULL DEFAULT 0, range_km INTEGER, tail_lift INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'in_service' CHECK(status IN ('in_service','workshop','retired')),
  odometer_km INTEGER NOT NULL DEFAULT 0, km_minor INTEGER NOT NULL DEFAULT 0, day_minor INTEGER NOT NULL DEFAULT 0,
  registered_on TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX vehicles_depot_status ON vehicles(depot_id, status);
CREATE TABLE shifts(
  id INTEGER PRIMARY KEY, driver_id INTEGER NOT NULL REFERENCES drivers(id), depot_id INTEGER NOT NULL REFERENCES depots(id),
  vehicle_id INTEGER REFERENCES vehicles(id), starts_at TEXT NOT NULL, ends_at TEXT NOT NULL,
  kind TEXT NOT NULL DEFAULT 'regular' CHECK(kind IN ('regular','standby','overtime')),
  status TEXT NOT NULL DEFAULT 'planned' CHECK(status IN ('planned','confirmed','worked','cancelled')),
  break_min INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX shifts_start ON shifts(starts_at);
CREATE INDEX shifts_driver ON shifts(driver_id, starts_at);
CREATE INDEX shifts_depot ON shifts(depot_id, starts_at);
CREATE TABLE routes(
  id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, depot_id INTEGER NOT NULL REFERENCES depots(id), planned_on TEXT NOT NULL,
  driver_id INTEGER REFERENCES drivers(id), vehicle_id INTEGER REFERENCES vehicles(id), shift_id INTEGER REFERENCES shifts(id),
  status TEXT NOT NULL CHECK(status IN ('draft','published','loading','out','completed','cancelled')),
  departs_at TEXT NOT NULL DEFAULT '', planned_end_at TEXT NOT NULL DEFAULT '', planned_km_x10 INTEGER NOT NULL DEFAULT 0,
  planned_drive_min INTEGER NOT NULL DEFAULT 0, planned_service_min INTEGER NOT NULL DEFAULT 0,
  planned_wait_min INTEGER NOT NULL DEFAULT 0, planned_break_min INTEGER NOT NULL DEFAULT 0,
  peak_g INTEGER NOT NULL DEFAULT 0, peak_l INTEGER NOT NULL DEFAULT 0, hard_violations INTEGER NOT NULL DEFAULT 0,
  late_stops INTEGER NOT NULL DEFAULT 0, stops_total INTEGER NOT NULL DEFAULT 0, stops_done INTEGER NOT NULL DEFAULT 0,
  published_at TEXT, started_at TEXT, completed_at TEXT, actual_km_x10 INTEGER, driver_seen_version INTEGER NOT NULL DEFAULT 0,
  note TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX routes_day ON routes(planned_on, depot_id);
CREATE INDEX routes_driver ON routes(driver_id, planned_on);
CREATE INDEX routes_vehicle ON routes(vehicle_id, planned_on);
CREATE INDEX routes_status ON routes(status, planned_on);
CREATE TABLE orders(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, customer_id INTEGER NOT NULL REFERENCES customers(id),
  customer_name TEXT NOT NULL, address_id INTEGER NOT NULL REFERENCES addresses(id), city TEXT NOT NULL, postal_code TEXT NOT NULL,
  recipient_name TEXT NOT NULL DEFAULT '', recipient_phone TEXT NOT NULL DEFAULT '',
  language TEXT NOT NULL DEFAULT 'nb' CHECK(language IN ('nb','en')), depot_id INTEGER NOT NULL REFERENCES depots(id),
  service TEXT NOT NULL DEFAULT 'delivery' CHECK(service IN ('delivery','pickup')),
  status TEXT NOT NULL CHECK(status IN ('new','planned','dispatched','out','delivered','failed','returned','on_hold','cancelled')),
  due_on TEXT NOT NULL, window_from_min INTEGER NOT NULL, window_to_min INTEGER NOT NULL,
  priority TEXT NOT NULL DEFAULT 'normal' CHECK(priority IN ('normal','express','critical')),
  weight_g INTEGER NOT NULL DEFAULT 0, volume_l INTEGER NOT NULL DEFAULT 0, parcels INTEGER NOT NULL DEFAULT 1,
  cooled INTEGER NOT NULL DEFAULT 0, needs_tail_lift INTEGER NOT NULL DEFAULT 0, pod_required INTEGER NOT NULL DEFAULT 0,
  delivery_code TEXT, cod_minor INTEGER NOT NULL DEFAULT 0, price_minor INTEGER NOT NULL DEFAULT 0,
  reference TEXT NOT NULL DEFAULT '', instructions TEXT NOT NULL DEFAULT '', attempts INTEGER NOT NULL DEFAULT 1,
  route_id INTEGER REFERENCES routes(id), delivered_at TEXT, import_id INTEGER, standing_id INTEGER,
  created_by INTEGER NOT NULL DEFAULT 0,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX orders_due ON orders(due_on, id);
CREATE INDEX orders_depot_due ON orders(depot_id, due_on, status);
CREATE INDEX orders_status_due ON orders(status, due_on, id);
CREATE INDEX orders_customer_due ON orders(customer_id, due_on);
CREATE INDEX orders_route ON orders(route_id);
CREATE INDEX orders_customer_name ON orders(customer_name, id);
CREATE TABLE stops(
  id INTEGER PRIMARY KEY, route_id INTEGER NOT NULL REFERENCES routes(id), order_id INTEGER NOT NULL REFERENCES orders(id),
  attempt INTEGER NOT NULL DEFAULT 1, seq INTEGER NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('pending','arrived','delivered','partial','failed','skipped')),
  day TEXT NOT NULL, depot_id INTEGER NOT NULL, customer_id INTEGER NOT NULL, driver_id INTEGER, area_id INTEGER NOT NULL,
  leg_m INTEGER NOT NULL DEFAULT 0, leg_drive_min INTEGER NOT NULL DEFAULT 0,
  planned_arrival_at TEXT NOT NULL DEFAULT '', planned_departure_at TEXT NOT NULL DEFAULT '', eta_at TEXT NOT NULL DEFAULT '',
  arrived_at TEXT, completed_at TEXT, on_time INTEGER, late_min INTEGER NOT NULL DEFAULT 0,
  late_reason TEXT NOT NULL DEFAULT '', failure_reason TEXT NOT NULL DEFAULT '', parcels_done INTEGER NOT NULL DEFAULT 0,
  recipient TEXT NOT NULL DEFAULT '', cod_collected_minor INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '',
  UNIQUE(order_id, attempt));
CREATE INDEX stops_route ON stops(route_id, seq);
CREATE INDEX stops_order ON stops(order_id);
CREATE INDEX stops_reports ON stops(day, depot_id, customer_id, driver_id, area_id, status, on_time, late_min, attempt);
CREATE TABLE daily_stats(
  day TEXT NOT NULL, depot_id INTEGER NOT NULL, stops INTEGER NOT NULL DEFAULT 0, windowed INTEGER NOT NULL DEFAULT 0,
  on_time INTEGER NOT NULL DEFAULT 0, late_min_sum INTEGER NOT NULL DEFAULT 0, failed INTEGER NOT NULL DEFAULT 0,
  delivered INTEGER NOT NULL DEFAULT 0, first_attempt_ok INTEGER NOT NULL DEFAULT 0, routes INTEGER NOT NULL DEFAULT 0,
  km_x10 INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(day, depot_id));
CREATE TABLE order_events(
  id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL REFERENCES orders(id), stop_id INTEGER, at TEXT NOT NULL,
  kind TEXT NOT NULL, actor TEXT NOT NULL DEFAULT '', detail TEXT NOT NULL DEFAULT '');
CREATE INDEX order_events_order ON order_events(order_id, at);
CREATE TABLE order_messages(
  id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL REFERENCES orders(id), at TEXT NOT NULL,
  channel TEXT NOT NULL CHECK(channel IN ('sms','email')),
  template TEXT NOT NULL CHECK(template IN ('planned','outForDelivery','delayed','failed','delivered')),
  recipient TEXT NOT NULL DEFAULT '', body TEXT NOT NULL DEFAULT '', cause TEXT NOT NULL DEFAULT '');
CREATE INDEX order_messages_order ON order_messages(order_id, at);
CREATE TABLE pod_blobs(
  sha256 TEXT PRIMARY KEY, content_type TEXT NOT NULL, size INTEGER NOT NULL, data BLOB NOT NULL);
CREATE TABLE pod_files(
  id INTEGER PRIMARY KEY, stop_id INTEGER NOT NULL REFERENCES stops(id), order_id INTEGER NOT NULL REFERENCES orders(id),
  kind TEXT NOT NULL CHECK(kind IN ('photo','document')), filename TEXT NOT NULL, sha256 TEXT NOT NULL REFERENCES pod_blobs(sha256),
  uploaded_by TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, UNIQUE(stop_id, sha256));
CREATE INDEX pod_files_stop ON pod_files(stop_id);
CREATE INDEX pod_files_order ON pod_files(order_id);
CREATE TABLE exceptions(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, kind TEXT NOT NULL,
  severity TEXT NOT NULL CHECK(severity IN ('low','medium','high')),
  status TEXT NOT NULL CHECK(status IN ('open','acknowledged','resolved')),
  order_id INTEGER REFERENCES orders(id), stop_id INTEGER REFERENCES stops(id), route_id INTEGER REFERENCES routes(id),
  vehicle_id INTEGER REFERENCES vehicles(id), driver_id INTEGER REFERENCES drivers(id), depot_id INTEGER NOT NULL REFERENCES depots(id),
  opened_at TEXT NOT NULL, due_at TEXT NOT NULL, assigned_to INTEGER, resolved_at TEXT, resolved_by TEXT,
  resolution TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX exceptions_status_due ON exceptions(status, due_at);
CREATE INDEX exceptions_depot ON exceptions(depot_id, status);
CREATE INDEX exceptions_order ON exceptions(order_id);
CREATE INDEX exceptions_route ON exceptions(route_id);
CREATE TABLE maintenance_plans(
  id INTEGER PRIMARY KEY, vehicle_id INTEGER NOT NULL REFERENCES vehicles(id), title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('service','cooling_unit','tachograph','tyres','inspection')),
  basis TEXT NOT NULL CHECK(basis IN ('interval','calendar')), every_days INTEGER, every_km INTEGER, rrule TEXT,
  start_on TEXT, lead_days INTEGER NOT NULL DEFAULT 14, last_done_on TEXT, last_done_km INTEGER,
  next_due_on TEXT, next_due_km INTEGER, active INTEGER NOT NULL DEFAULT 1,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX plans_vehicle ON maintenance_plans(vehicle_id);
CREATE INDEX plans_due ON maintenance_plans(active, next_due_on);
CREATE TABLE maintenance_plan_dates(
  plan_id INTEGER NOT NULL REFERENCES maintenance_plans(id), due_on TEXT NOT NULL, PRIMARY KEY(plan_id, due_on));
CREATE TABLE work_orders(
  id INTEGER PRIMARY KEY, number TEXT NOT NULL UNIQUE, vehicle_id INTEGER NOT NULL REFERENCES vehicles(id),
  plan_id INTEGER REFERENCES maintenance_plans(id), kind TEXT NOT NULL CHECK(kind IN ('planned','repair','inspection')),
  title TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN ('open','scheduled','in_progress','done','cancelled')),
  due_on TEXT NOT NULL, from_on TEXT, to_on TEXT, odometer_km INTEGER, workshop TEXT NOT NULL DEFAULT '',
  labour_minor INTEGER NOT NULL DEFAULT 0, parts_minor INTEGER NOT NULL DEFAULT 0, currency TEXT NOT NULL DEFAULT 'NOK',
  note TEXT NOT NULL DEFAULT '', completed_at TEXT,
  version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX work_orders_vehicle ON work_orders(vehicle_id, from_on);
CREATE INDEX work_orders_status ON work_orders(status, due_on);
CREATE TABLE work_order_lines(
  id INTEGER PRIMARY KEY, work_order_id INTEGER NOT NULL REFERENCES work_orders(id), pos INTEGER NOT NULL,
  description TEXT NOT NULL, qty_x100 INTEGER NOT NULL DEFAULT 100, unit_minor INTEGER NOT NULL DEFAULT 0);
CREATE INDEX work_order_lines_wo ON work_order_lines(work_order_id, pos);
CREATE TABLE imports(
  id INTEGER PRIMARY KEY, filename TEXT NOT NULL, customer_id INTEGER REFERENCES customers(id),
  status TEXT NOT NULL CHECK(status IN ('parsed','committed','discarded')), rows INTEGER NOT NULL DEFAULT 0,
  problems INTEGER NOT NULL DEFAULT 0, new_addresses INTEGER NOT NULL DEFAULT 0, created_by INTEGER NOT NULL DEFAULT 0,
  committed_at TEXT, version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX imports_user ON imports(created_by, id);
CREATE TABLE import_rows(
  id INTEGER PRIMARY KEY, import_id INTEGER NOT NULL REFERENCES imports(id), line INTEGER NOT NULL,
  json TEXT NOT NULL DEFAULT '{}', problems TEXT NOT NULL DEFAULT '{}', order_id INTEGER);
CREATE INDEX import_rows_import ON import_rows(import_id, line);
CREATE TABLE standing_orders(
  id INTEGER PRIMARY KEY, customer_id INTEGER NOT NULL REFERENCES customers(id), address_id INTEGER NOT NULL REFERENCES addresses(id),
  rrule TEXT NOT NULL, start_on TEXT NOT NULL, window_from_min INTEGER NOT NULL, window_to_min INTEGER NOT NULL,
  weight_g INTEGER NOT NULL DEFAULT 0, volume_l INTEGER NOT NULL DEFAULT 0, parcels INTEGER NOT NULL DEFAULT 1,
  cooled INTEGER NOT NULL DEFAULT 0, price_minor INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1,
  generated_to_on TEXT, version INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL DEFAULT '');
CREATE INDEX standing_customer ON standing_orders(customer_id);
CREATE INDEX standing_active ON standing_orders(active);
CREATE TABLE standing_order_dates(
  standing_id INTEGER NOT NULL REFERENCES standing_orders(id), due_on TEXT NOT NULL, order_id INTEGER,
  PRIMARY KEY(standing_id, due_on));
`
