// TASK A4, A5, A6 — authentication, authorization and accounting middleware. YOURS.
package middleware

import (
	"net/http"

	"onprem_release/internal/auth"
	"onprem_release/internal/httpx"
	"onprem_release/internal/model"
	"onprem_release/internal/store"

	"strings"
)

// TASK A4 — AuthN.
//
// Read "Authorization: Bearer <token>", validate it with auth.ValidateToken, make sure
// the user STILL EXISTS (s.GetUserByID), put a model.UserContext into the request
// context (model.ContextWithUser), then call next. On any problem answer 401 with a
// generic message. The role must come from the database, not from the token.
//
// Accounting hook: after the user is VERIFIED, fill the audit info of the request so the
// Audit middleware can log who it was:
//
//	if info := model.AuditInfoFromContext(ctx); info != nil { id := user.ID; info.UserID = &id; info.Username = user.Username }
//
// Never copy a username from an unverified token into the log.
func AuthN(s *store.Store) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {

			authHeader := r.Header.Get("Authorization")

			parts := strings.SplitN(authHeader, " ", 2)
			if len(parts) != 2 || parts[0] != "Bearer" {
				http.Error(w, "Unauthorized", http.StatusUnauthorized)
				return
			}

			claims, err := auth.ValidateToken(parts[1])
			if err != nil {
				http.Error(w, "Invalid Token", http.StatusUnauthorized)
				return
			}

			user, err := s.GetUserByID(r.Context(), claims.UserID)
			if err != nil || user == nil {
				httpx.Error(w, http.StatusUnauthorized, "unauthorized")
				return
			}

			userContext := model.UserContext{
				ID:       user.ID,
				Username: user.Username,
				Role:     user.Role,
			}

			context := model.ContextWithUser(r.Context(), userContext)

			if info := model.AuditInfoFromContext(context); info != nil {
				id := user.ID
				info.UserID = &id
				info.Username = user.Username
			}

			next.ServeHTTP(w, r.WithContext(context))
		})
	}
}
