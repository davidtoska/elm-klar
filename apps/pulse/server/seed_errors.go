package main

import (
	"database/sql"
	"encoding/json"
	"math/rand/v2"
	"strings"
	"time"
)

type errorFrame struct {
	Function string `json:"function"`
	File     string `json:"file"`
	Line     int    `json:"line"`
	InApp    bool   `json:"inApp"`
}

// errorShape is what a kind of line looks like as an exception: the function of the service's own code it ends in.
// line is the index in logTemplates.
type errorShape struct {
	line                    int
	title, module, function string
}

var errorShapes = []errorShape{
	{9, "Unhandled error in POST /api/v1/payments", "payments/handler", "createPayment"},
	{10, "Upstream request timeout", "upstream/client", "fetchUpstream"},
	{11, "Connection refused by upstream", "upstream/pool", "openConnection"},
	{12, "Timeout while waiting for a lock", "store/locks", "acquireLock"},
	{13, "Out of memory in a worker", "worker/batch", "loadBatch"},
}

// errorStack is how a language writes a stack: the file ending, the frames of the runtime above the service's own
// function, and those of the framework that called it.
type errorStack struct {
	language, ending string
	above, below     []errorFrame
}

var errorStacks = []errorStack{
	{"go", ".go", []errorFrame{{"runtime.gopanic", "runtime/panic.go", 914, false}, {"net/http.(*Transport).roundTrip", "net/http/transport.go", 602, false}},
		[]errorFrame{{"net/http.HandlerFunc.ServeHTTP", "net/http/server.go", 2136, false}, {"middleware.Recover.func1", "middleware/recover.go", 31, false}, {"middleware.Trace.func1", "middleware/trace.go", 58, false}, {"net/http.serverHandler.ServeHTTP", "net/http/server.go", 2938, false}, {"net/http.(*conn).serve", "net/http/server.go", 2009, false}, {"runtime.goexit", "runtime/asm_amd64.s", 1650, false}}},
	{"java", ".java", []errorFrame{{"java.net.SocketInputStream.read", "SocketInputStream.java", 186, false}, {"java.util.concurrent.FutureTask.get", "FutureTask.java", 205, false}},
		[]errorFrame{{"jdk.internal.reflect.DirectMethodHandleAccessor.invoke", "DirectMethodHandleAccessor.java", 103, false}, {"web.method.InvocableHandlerMethod.invoke", "InvocableHandlerMethod.java", 255, false}, {"web.servlet.DispatcherServlet.doDispatch", "DispatcherServlet.java", 1089, false}, {"web.filter.RequestFilter.doFilter", "RequestFilter.java", 116, false}, {"java.util.concurrent.ThreadPoolExecutor.runWorker", "ThreadPoolExecutor.java", 1144, false}, {"java.lang.Thread.run", "Thread.java", 1583, false}}},
	{"kotlin", ".kt", []errorFrame{{"kotlinx.coroutines.TimeoutKt.withTimeout", "Timeout.kt", 101, false}, {"java.net.http.HttpClientImpl.send", "HttpClientImpl.java", 866, false}},
		[]errorFrame{{"server.routing.Routing.executeResult", "Routing.kt", 190, false}, {"server.pipeline.SuspendFunctionGun.loop", "SuspendFunctionGun.kt", 120, false}, {"kotlin.coroutines.jvm.internal.BaseContinuationImpl.resumeWith", "ContinuationImpl.kt", 33, false}, {"kotlinx.coroutines.DispatchedTask.run", "DispatchedTask.kt", 104, false}, {"kotlinx.coroutines.scheduling.CoroutineScheduler.runWorker", "CoroutineScheduler.kt", 802, false}, {"java.lang.Thread.run", "Thread.java", 1583, false}}},
	{"python", ".py", []errorFrame{{"socket.create_connection", "socket.py", 851, false}, {"http.client.HTTPConnection.connect", "http/client.py", 1009, false}},
		[]errorFrame{{"app.wsgi.dispatch_request", "app/wsgi.py", 880, false}, {"app.wsgi.full_dispatch_request", "app/wsgi.py", 897, false}, {"app.middleware.trace", "app/middleware.py", 44, false}, {"server.worker.handle_request", "server/worker.py", 135, false}, {"server.worker.run", "server/worker.py", 118, false}, {"threading.Thread.run", "threading.py", 1010, false}}},
	{"typescript", ".ts", []errorFrame{{"ClientRequest.<anonymous>", "node:internal/http", 417, false}, {"Socket.emit", "node:events", 519, false}},
		[]errorFrame{{"Layer.handle", "router/layer.js", 95, false}, {"next", "router/route.js", 149, false}, {"trace", "middleware/trace.js", 22, false}, {"Router.process", "router/index.js", 284, false}, {"process.processTicksAndRejections", "node:internal/process/task_queues", 95, false}, {"Server.onRequest", "server.js", 71, false}}},
}

// frames is the stack of a shape in a language, seven to nine frames with one of the service's own.
func (s errorStack) frames(shape errorShape, n int) []errorFrame {
	own := errorFrame{strings.ReplaceAll(shape.module, "/", ".") + "." + shape.function, "src/" + shape.module + s.ending, 40 + 37*n, true}
	out := append([]errorFrame{}, s.above...)
	out = append(out, own)
	return append(out, s.below[:4+n%3]...)
}

// seedErrors writes the templates, makes the groups of the lines that are there, and gives them a past: when each was
// first seen, who has it, and what was decided about it.
func seedErrors(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	for _, stack := range errorStacks {
		for i, shape := range errorShapes {
			frames := stack.frames(shape, i)
			own := frames[len(stack.above)]
			raw, _ := json.Marshal(frames)
			if _, err := tx.Exec(`INSERT INTO error_templates(line_template,language,title,culprit,frames_json) VALUES(?,?,?,?,?)`, shape.line, stack.language, shape.title, own.File+" in "+shape.function, string(raw)); err != nil {
				return err
			}
		}
	}
	if err := syncErrors(tx, now); err != nil {
		return err
	}
	type made struct{ id, service, first, last int64 }
	var list []made
	rows, err := tx.Query(`SELECT g.id,g.service_id,g.first_seen,k.last_seen FROM error_groups g JOIN error_group_counters k ON k.group_id=g.id ORDER BY g.fingerprint`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var m made
		if err = rows.Scan(&m.id, &m.service, &m.first, &m.last); err != nil {
			rows.Close()
			return err
		}
		list = append(list, m)
	}
	rows.Close()
	var people []int64
	if people, err = idsOf(tx, `SELECT id FROM users WHERE active=1 AND role IN('lead','engineer') ORDER BY id`); err != nil {
		return err
	}
	for i, m := range list {
		first := m.first
		if rng.IntN(4) > 0 { // three of four are older than the lines that are kept: a deploy brought them
			var at string
			err = tx.QueryRow(`SELECT at FROM deploys WHERE service_id=? AND at<? AND at>? ORDER BY at DESC,id DESC LIMIT 1 OFFSET ?`,
				m.service, stamp(time.UnixMilli(m.first)), stamp(now.Add(-90*24*time.Hour)), rng.IntN(4)).Scan(&at)
			if err == nil {
				first = min(first, stampMillis(at)+int64(1+rng.IntN(90))*60000)
			} else if err != sql.ErrNoRows {
				return err
			}
		}
		deploy, err := deployAt(tx, m.service, first)
		if err != nil {
			return err
		}
		var assignee any
		if len(people) > 0 && rng.IntN(5) < 2 {
			assignee = people[rng.IntN(len(people))]
		}
		status, resolved, regressed := "unresolved", any(nil), false
		switch i % 7 {
		case 2:
			status = "ignored"
		case 4:
			status, resolved = "resolved", stamp(time.UnixMilli(m.last).Add(time.Minute))
		case 5:
			regressed = true
		}
		if _, err = tx.Exec(`UPDATE error_groups SET first_seen=?,first_seen_deploy_id=?,assignee_id=?,status=?,resolved_at=? WHERE id=?`, first, deploy, assignee, status, resolved, m.id); err != nil {
			return err
		}
		if regressed {
			at := (m.first + m.last) / 2
			if deploy, err = deployAt(tx, m.service, at); err != nil {
				return err
			}
			if _, err = tx.Exec(`UPDATE error_group_counters SET regressed=1,regressed_at=?,regressed_deploy_id=? WHERE group_id=?`, at, deploy, m.id); err != nil {
				return err
			}
		}
	}
	return nil
}

func idsOf(db DB, query string, args ...any) ([]int64, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []int64
	for rows.Next() {
		var id int64
		if err = rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}
