package api

import (
	"context"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// ServiceStatus is what operators tell the apps (`voxbar-server status
// set`, kept in the store): a notice shown in the app ("AI answers are slow
// right now"), and the oldest app version VoxBar Cloud still serves.
type ServiceStatus struct {
	Notice        *ServiceNotice `json:"notice"`
	MinAppVersion string         `json:"min_app_version"`
}

// ServiceNotice is a message for every app, in English and Chinese.
type ServiceNotice struct {
	// Level is "info" or "warning".
	Level string `json:"level"`
	EN    string `json:"en"`
	ZH    string `json:"zh"`
}

// statusCache reads the status from the store at most every few seconds,
// so a change reaches every instance quickly without a query per request.
type statusCache struct {
	mu      sync.Mutex
	checked time.Time
	status  ServiceStatus
}

func (s *Server) serviceStatus() ServiceStatus {
	c := &s.status
	c.mu.Lock()
	defer c.mu.Unlock()
	now := s.now()
	if !c.checked.IsZero() && now.Sub(c.checked) < 5*time.Second {
		return c.status
	}
	c.checked = now
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	st, err := s.Store.ServiceStatus(ctx)
	if err != nil {
		// Keep telling what was last known.
		return c.status
	}
	c.status = ServiceStatus{MinAppVersion: st.MinAppVersion}
	if st.NoticeEN != "" || st.NoticeZH != "" {
		c.status.Notice = &ServiceNotice{Level: st.NoticeLevel, EN: st.NoticeEN, ZH: st.NoticeZH}
	}
	return c.status
}

// statusHandler tells the app the notice and the minimum version.
func (s *Server) statusHandler(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Cache-Control", "max-age=60")
	writeJSON(w, http.StatusOK, s.serviceStatus())
}

var clientVersion = regexp.MustCompile(`^voxbar/(\d+(?:\.\d+)*)`)

// olderThan reports whether version a is older than b (dotted numbers).
func olderThan(a, b string) bool {
	x, y := strings.Split(a, "."), strings.Split(b, ".")
	for i := 0; i < len(x) || i < len(y); i++ {
		var xi, yi int
		if i < len(x) {
			xi, _ = strconv.Atoi(x[i])
		}
		if i < len(y) {
			yi, _ = strconv.Atoi(y[i])
		}
		if xi != yi {
			return xi < yi
		}
	}
	return false
}

// tooOld reports whether the request comes from an app older than the
// minimum version (development builds, "voxbar/dev", aren't held back).
func (s *Server) tooOld(r *http.Request) bool {
	min := s.serviceStatus().MinAppVersion
	if min == "" {
		return false
	}
	client := r.Header.Get("X-VoxBar-Client")
	if strings.HasPrefix(client, "voxbar/dev") {
		return false
	}
	m := clientVersion.FindStringSubmatch(client)
	return m == nil || olderThan(m[1], min)
}

// requireCurrentApp answers 426 app_update_required to apps older than
// the minimum version.
func (s *Server) requireCurrentApp(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if s.tooOld(r) {
			writeError(w, http.StatusUpgradeRequired, "app_update_required",
				"Update VoxBar to keep using VoxBar Cloud.")
			return
		}
		next(w, r)
	}
}
