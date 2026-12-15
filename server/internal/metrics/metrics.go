// Package metrics keeps the server's counters, gauges and histograms and
// writes them in the Prometheus text format (version 0.0.4), without the
// Prometheus client library: VoxBar Cloud needs a handful of metrics, not
// its dependencies.
package metrics

import (
	"fmt"
	"io"
	"math"
	"sort"
	"strconv"
	"strings"
	"sync"
)

// Registry holds every metric; Write renders them sorted by name.
type Registry struct {
	mu      sync.Mutex
	metrics map[string]metric
}

type metric interface {
	write(w io.Writer, name string)
}

// NewRegistry returns an empty registry.
func NewRegistry() *Registry { return &Registry{metrics: map[string]metric{}} }

func (r *Registry) add(name string, m metric) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if _, ok := r.metrics[name]; ok {
		panic("metrics: duplicate " + name)
	}
	r.metrics[name] = m
}

// Write renders all metrics.
func (r *Registry) Write(w io.Writer) {
	r.mu.Lock()
	names := make([]string, 0, len(r.metrics))
	for n := range r.metrics {
		names = append(names, n)
	}
	r.mu.Unlock()
	sort.Strings(names)
	for _, n := range names {
		r.mu.Lock()
		m := r.metrics[n]
		r.mu.Unlock()
		m.write(w, n)
	}
}

// series is the shared label handling: values per label set.
type series struct {
	help   string
	kind   string
	labels []string
	mu     sync.Mutex
	keys   map[string][]string // label values by key
}

func newSeries(help, kind string, labels []string) *series {
	return &series{help: help, kind: kind, labels: labels, keys: map[string][]string{}}
}

func (s *series) key(values []string) string {
	if len(values) != len(s.labels) {
		panic(fmt.Sprintf("metrics: %d label values for %d labels", len(values), len(s.labels)))
	}
	k := strings.Join(values, "\xff")
	if _, ok := s.keys[k]; !ok {
		s.keys[k] = append([]string(nil), values...)
	}
	return k
}

func (s *series) header(w io.Writer, name string) {
	fmt.Fprintf(w, "# HELP %s %s\n# TYPE %s %s\n", name, s.help, name, s.kind)
}

func (s *series) sortedKeys() []string {
	keys := make([]string, 0, len(s.keys))
	for k := range s.keys {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// labelText renders {a="x",b="y"} plus extra pairs (le for buckets).
func (s *series) labelText(values []string, extra ...string) string {
	var parts []string
	for i, l := range s.labels {
		parts = append(parts, l+`="`+escape(values[i])+`"`)
	}
	for i := 0; i+1 < len(extra); i += 2 {
		parts = append(parts, extra[i]+`="`+extra[i+1]+`"`)
	}
	if len(parts) == 0 {
		return ""
	}
	return "{" + strings.Join(parts, ",") + "}"
}

func escape(v string) string {
	return strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", `\n`).Replace(v)
}

func format(v float64) string {
	if math.IsInf(v, 1) {
		return "+Inf"
	}
	return strconv.FormatFloat(v, 'g', -1, 64)
}

// CounterVec counts events per label set.
type CounterVec struct {
	*series
	values map[string]float64
}

// NewCounter registers a counter with [labels].
func (r *Registry) NewCounter(name, help string, labels ...string) *CounterVec {
	c := &CounterVec{series: newSeries(help, "counter", labels), values: map[string]float64{}}
	r.add(name, c)
	return c
}

// Add adds [v] (>= 0) for the label values.
func (c *CounterVec) Add(v float64, values ...string) {
	if v < 0 {
		return
	}
	c.mu.Lock()
	c.values[c.key(values)] += v
	c.mu.Unlock()
}

// Inc adds one.
func (c *CounterVec) Inc(values ...string) { c.Add(1, values...) }

// Value is the count for the label values (tests).
func (c *CounterVec) Value(values ...string) float64 {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.values[strings.Join(values, "\xff")]
}

func (c *CounterVec) write(w io.Writer, name string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.header(w, name)
	for _, k := range c.sortedKeys() {
		fmt.Fprintf(w, "%s%s %s\n", name, c.labelText(c.keys[k]), format(c.values[k]))
	}
}

// GaugeVec holds a current value per label set.
type GaugeVec struct {
	*series
	values map[string]float64
}

// NewGauge registers a gauge with [labels].
func (r *Registry) NewGauge(name, help string, labels ...string) *GaugeVec {
	g := &GaugeVec{series: newSeries(help, "gauge", labels), values: map[string]float64{}}
	r.add(name, g)
	return g
}

// Add changes the gauge by [v] (negative to lower it).
func (g *GaugeVec) Add(v float64, values ...string) {
	g.mu.Lock()
	g.values[g.key(values)] += v
	g.mu.Unlock()
}

// Set sets the gauge.
func (g *GaugeVec) Set(v float64, values ...string) {
	g.mu.Lock()
	g.values[g.key(values)] = v
	g.mu.Unlock()
}

func (g *GaugeVec) write(w io.Writer, name string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.header(w, name)
	for _, k := range g.sortedKeys() {
		fmt.Fprintf(w, "%s%s %s\n", name, g.labelText(g.keys[k]), format(g.values[k]))
	}
}

// HistogramVec counts observations into cumulative buckets per label set.
type HistogramVec struct {
	*series
	bounds []float64
	counts map[string][]uint64 // per bucket, then +Inf
	sums   map[string]float64
}

// LatencyBuckets suit request and model latencies in seconds (AI answers
// take seconds to minutes).
var LatencyBuckets = []float64{0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60, 120}

// NewHistogram registers a histogram with upper [bounds] and [labels].
func (r *Registry) NewHistogram(name, help string, bounds []float64, labels ...string) *HistogramVec {
	h := &HistogramVec{
		series: newSeries(help, "histogram", labels),
		bounds: append([]float64(nil), bounds...),
		counts: map[string][]uint64{},
		sums:   map[string]float64{},
	}
	r.add(name, h)
	return h
}

// Observe records [v] for the label values.
func (h *HistogramVec) Observe(v float64, values ...string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	k := h.key(values)
	counts := h.counts[k]
	if counts == nil {
		counts = make([]uint64, len(h.bounds)+1)
		h.counts[k] = counts
	}
	i := sort.SearchFloat64s(h.bounds, v)
	counts[i]++
	h.sums[k] += v
}

// Count is the number of observations for the label values (tests).
func (h *HistogramVec) Count(values ...string) uint64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	var n uint64
	for _, c := range h.counts[strings.Join(values, "\xff")] {
		n += c
	}
	return n
}

func (h *HistogramVec) write(w io.Writer, name string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.header(w, name)
	for _, k := range h.sortedKeys() {
		values := h.keys[k]
		var cumulative uint64
		for i, c := range h.counts[k] {
			cumulative += c
			le := math.Inf(1)
			if i < len(h.bounds) {
				le = h.bounds[i]
			}
			fmt.Fprintf(w, "%s_bucket%s %d\n", name, h.labelText(values, "le", format(le)), cumulative)
		}
		fmt.Fprintf(w, "%s_sum%s %s\n", name, h.labelText(values), format(h.sums[k]))
		fmt.Fprintf(w, "%s_count%s %d\n", name, h.labelText(values), cumulative)
	}
}
