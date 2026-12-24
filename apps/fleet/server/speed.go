package main

// speedSQL are the indexes the measurement on the full seed asked for (F34): the exception queue in its
// own order, how often an address is used, the reasons of the two reports, and their sums per area and weekday
// and per customer.
const speedSQL = `
CREATE INDEX exceptions_due ON exceptions(due_at, id);
CREATE INDEX orders_address ON orders(address_id);
CREATE INDEX stops_failed ON stops(day, depot_id, failure_reason) WHERE status='failed';
CREATE INDEX stops_weekday ON stops(area_id, strftime('%w',day), status, attempt, day, depot_id);
CREATE INDEX stops_late ON stops(day, depot_id, late_reason, late_min) WHERE on_time=0;
CREATE INDEX stops_customer ON stops(customer_id, status, attempt, on_time, late_min, day, depot_id);
`
