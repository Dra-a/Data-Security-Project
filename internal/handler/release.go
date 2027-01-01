package handler

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"onprem_release/internal/anonymize"
	"onprem_release/internal/httpx"
	"onprem_release/internal/model"
)

type releaseRequest struct {
	K *int `json:"k"`
	L *int `json:"l"`
}

// CreateRelease handles POST /api/v1/release (TASK R5, admin only).
func (h *Handler) CreateRelease(w http.ResponseWriter, r *http.Request) {
	var req releaseRequest
	if err := httpx.DecodeJSON(w, r, &req); err != nil && !errors.Is(err, io.EOF) {
		httpx.Error(w, http.StatusBadRequest, "invalid request body")
		return
	}

	k := h.Policy.Release.K
	l := h.Policy.Release.L
	if req.K != nil {
		k = *req.K
	}
	if req.L != nil {
		l = *req.L
	}

	if k < 2 || k > 100 || l < 1 || l > k {
		httpx.Error(w, http.StatusBadRequest, "k must be 2..100 and l must be 1..k")
		return
	}

	participants, err := h.Store.AllParticipants(r.Context())
	if err != nil {
		httpx.ServerError(w, err)
		return
	}

	rows, report := anonymize.Anonymize(participants, h.Policy.Release, k, l)

	if len(rows) == 0 || report.SuppressedPct > h.Policy.Release.MaxSuppressionPct {
		httpx.JSON(w, http.StatusUnprocessableEntity, map[string]any{
			"error":  "too many rows suppressed",
			"report": report,
		})
		return
	}

	reportJSON, err := json.Marshal(report)
	if err != nil {
		httpx.ServerError(w, err)
		return
	}
	dataJSON, err := json.Marshal(rows)
	if err != nil {
		httpx.ServerError(w, err)
		return
	}

	createdBy := ""
	if user, ok := model.UserFromContext(r.Context()); ok {
		createdBy = user.Username
	}

	id, err := h.Store.SaveRelease(r.Context(), createdBy, string(reportJSON), string(dataJSON))
	if err != nil {
		httpx.ServerError(w, err)
		return
	}

	httpx.JSON(w, http.StatusCreated, map[string]any{
		"release_id": id,
		"report":     report,
	})
}
