package api

import (
	"encoding/json"
	"net/http"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// ServiceStatus is what operators tell the apps (VOXBAR_STATUS_FILE, JSON):
// a notice shown in the app ("AI answers are slow right now"), and the
// oldest app version VoxBar Cloud still serves.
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

// statusFile reads the status file again when it changes (checked at most
// every few seconds), so a notice goes out without a restart.
type statusFile struct {
	path    string
	mu      sync.Mutex
	checked time.Time
	modTime time.Time
	status  ServiceStatus
}

func (f *statusFile) get(now time.Time) ServiceStatus {
	if f == nil || f.path == "" {
		return ServiceStatus{}
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if now.Sub(f.checked) < 5*time.Second {
		return f.status
	}
	f.checked = now
	info, err := os.Stat(f.path)
	if err != nil {
		f.status = ServiceStatus{}
		return f.status
	}
	if info.ModTime().Equal(f.modTime) {
		return f.status
	}
	data, err := os.ReadFile(f.path)
	var st ServiceStatus
	if err == nil && json.Unmarshal(data, &st) == nil {
		if st.Notice != nil && st.Notice.EN == "" && st.Notice.ZH == "" {
			st.Notice = nil
		}
		f.status = st
		f.modTime = info.ModTime()
	}
	return f.status
}

func (s *Server) serviceStatus() ServiceStatus { return s.status.get(s.now()) }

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
