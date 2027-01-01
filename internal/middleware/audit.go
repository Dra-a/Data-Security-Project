package middleware

import (
	"context"
	"log"
	"net/http"
	"unicode/utf8"

	"onprem_release/internal/httpx"
	"onprem_release/internal/model"
	"onprem_release/internal/store"
)

// TASK A6 — accounting.
//
// Audit is the OUTERMOST middleware of a route, so it also records denied requests
// (401, 403) and login attempts (including 429).
//  1. create `info := &model.AuditInfo{}` and put it into the request context
//     (model.ContextWithAuditInfo) BEFORE calling next; AuthN and Login fill it in
//  2. wrap the ResponseWriter with httpx.NewStatusRecorder to learn the status code
//  3. after next has run, write one row with s.InsertAuditLog: user id and username
//     from info (empty when unknown), method, path, query, status code,
//     httpx.ClientIP(r) and the user agent. If writing fails, log it and carry on.
//
// Use context.WithoutCancel(r.Context()) so a client that disconnects does not lose the entry.
// audit_logs.username is VARCHAR(50): cut a longer attempted username to 50 characters,
// otherwise the INSERT fails and an attacker's login attempt disappears from the log.
// Never store a password or a token.
func Audit(s *store.Store) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {

			info := &model.AuditInfo{}
			ctx := model.ContextWithAuditInfo(r.Context(), info)
			r = r.WithContext(ctx)

			recorder := httpx.NewStatusRecorder(w)

			next.ServeHTTP(recorder, r)

			var userID *int
			username := ""

			if info.UserID != nil {
				id := *info.UserID
				userID = &id
			}

			username = info.Username

			if utf8.RuneCountInString(username) > 50 {
				runes := []rune(username)
				username = string(runes[:50])
			}

			auditLog := model.AuditLog{
				UserID:     userID,
				Username:   username,
				Method:     r.Method,
				Path:       r.URL.Path,
				Query:      r.URL.RawQuery,
				StatusCode: recorder.Status,
				IPAddress:  httpx.ClientIP(r),
				UserAgent:  r.UserAgent(),
			}

			if err := s.InsertAuditLog(
				context.WithoutCancel(r.Context()),
				auditLog,
			); err != nil {
				log.Printf("failed to insert audit log: %v", err)
			}
		})
	}
}
