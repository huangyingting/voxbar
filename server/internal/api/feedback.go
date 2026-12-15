package api

import (
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/huangyingting/voxbar/server/internal/store"
)

const (
	maxFeedbackRunes = 5000
	maxContactRunes  = 200
	maxReportBytes   = 512 << 10
)

type feedbackRequest struct {
	Message string `json:"message"`
	Contact string `json:"contact"`
	Report  string `json:"report"`
}

// feedback keeps a problem report from the app, signed in or not, and
// answers with the reference the user can quote.
func (s *Server) feedback(w http.ResponseWriter, r *http.Request) {
	var req feedbackRequest
	if !readJSON(w, r, &req) {
		return
	}
	message := strings.TrimSpace(req.Message)
	contact := strings.TrimSpace(req.Contact)
	if message == "" {
		writeError(w, http.StatusBadRequest, "empty", "Say what happened.")
		return
	}
	if utf8.RuneCountInString(message) > maxFeedbackRunes || utf8.RuneCountInString(contact) > maxContactRunes ||
		len(req.Report) > maxReportBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "too_large", "This report is too long.")
		return
	}
	t := traceOf(r)
	f := store.Feedback{
		ID:      store.NewID(),
		Client:  t.Client,
		Contact: contact,
		Message: message,
		Report:  req.Report,
	}
	// Signed in, the report is tied to the account (and goes with it).
	if token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok {
		if id, err := s.Tokens.Verify(strings.TrimSpace(token)); err == nil {
			if _, err := s.Store.AccountByID(r.Context(), id); err == nil {
				f.AccountID = id
				t.Account = id
			}
		}
	}
	if err := s.Store.AddFeedback(r.Context(), f); err != nil {
		t.UpstreamErr = err.Error()
		writeError(w, http.StatusInternalServerError, "internal", "Something went wrong.")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{"id": f.ID, "reference": f.Reference()})
}

// limitFeedback allows a few reports per IP in ten minutes.
func (s *Server) limitFeedback(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.feedbackLimit.allow(s.clientIP(r), s.now()) {
			writeError(w, http.StatusTooManyRequests, "rate_limited", "Too many reports. Try again in a few minutes.")
			return
		}
		next(w, r)
	}
}

func newFeedbackLimiter() *limiter { return newLimiter(5, 10*time.Minute) }
