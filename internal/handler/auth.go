package handler

import (
	"errors"
	"net/http"
	"sync"
	"time"

	"onprem_release/internal/auth"
	"onprem_release/internal/httpx"
	"onprem_release/internal/model"
	"onprem_release/internal/store"
)

const (
	maxLoginFailures = 5
	lockoutDuration  = 15 * time.Minute
	// dummyHash matches the Argon2id format in internal/auth/password.go so unknown-user
	// attempts take comparable time to wrong-password attempts.
	dummyHash = "00000000000000000000000000000000$0000000000000000000000000000000000000000000000000000000000000000"
)

var (
	loginMu     sync.Mutex
	loginFails  = map[string]int{}
	lockedUntil = map[string]time.Time{}
)

type loginRequest struct {
	Username string `json:"username"`
	Password string `json:"password"`
}

func isLocked(username string, now time.Time) bool {
	loginMu.Lock()
	defer loginMu.Unlock()
	until, ok := lockedUntil[username]
	if !ok {
		return false
	}
	if now.Before(until) {
		return true
	}
	delete(lockedUntil, username)
	return false
}

func recordLoginFailure(username string, now time.Time) {
	loginMu.Lock()
	defer loginMu.Unlock()
	loginFails[username]++
	if loginFails[username] >= maxLoginFailures {
		lockedUntil[username] = now.Add(lockoutDuration)
		loginFails[username] = 0
	}
}

func resetLoginFailures(username string) {
	loginMu.Lock()
	defer loginMu.Unlock()
	delete(loginFails, username)
	delete(lockedUntil, username)
}

// Login handles POST /api/v1/login (TASK A1).
func (h *Handler) Login(w http.ResponseWriter, r *http.Request) {
	var req loginRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil || req.Username == "" || req.Password == "" {
		httpx.Error(w, http.StatusBadRequest, "username and password are required")
		return
	}

	info := model.AuditInfoFromContext(r.Context())
	if info != nil {
		info.Username = req.Username
	}

	now := time.Now()
	if isLocked(req.Username, now) {
		httpx.Error(w, http.StatusTooManyRequests, "account locked, try again later")
		return
	}

	user, err := h.Store.GetUserByUsername(r.Context(), req.Username)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			_ = auth.CheckPassword(req.Password, dummyHash)
			recordLoginFailure(req.Username, now)
			httpx.Error(w, http.StatusUnauthorized, "invalid credentials")
			return
		}
		httpx.ServerError(w, err)
		return
	}

	if !auth.CheckPassword(req.Password, user.PasswordHash) {
		recordLoginFailure(req.Username, now)
		httpx.Error(w, http.StatusUnauthorized, "invalid credentials")
		return
	}

	resetLoginFailures(req.Username)

	token, err := auth.GenerateToken(user, h.Cfg.JWTTTL)
	if err != nil {
		httpx.ServerError(w, err)
		return
	}

	if info != nil {
		uid := user.ID
		info.UserID = &uid
	}

	httpx.JSON(w, http.StatusOK, map[string]string{"token": token})
}
