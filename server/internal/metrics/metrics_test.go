package metrics

import (
	"strings"
	"testing"
)

func TestWritesPrometheusText(t *testing.T) {
	r := NewRegistry()
	c := r.NewCounter("b_total", "Things.", "kind")
	c.Inc(`a"b`)
	c.Add(2, "x")
	c.Add(-1, "x") // counters only go up
	g := r.NewGauge("a_gauge", "Level.")
	g.Add(3)
	g.Add(-1)
	h := r.NewHistogram("c_seconds", "Time.", []float64{0.1, 1}, "route")
	h.Observe(0.05, "/x")
	h.Observe(0.5, "/x")
	h.Observe(5, "/x")

	var out strings.Builder
	r.Write(&out)
	want := `# HELP a_gauge Level.
# TYPE a_gauge gauge
a_gauge 2
# HELP b_total Things.
# TYPE b_total counter
b_total{kind="a\"b"} 1
b_total{kind="x"} 2
# HELP c_seconds Time.
# TYPE c_seconds histogram
c_seconds_bucket{route="/x",le="0.1"} 1
c_seconds_bucket{route="/x",le="1"} 2
c_seconds_bucket{route="/x",le="+Inf"} 3
c_seconds_sum{route="/x"} 5.55
c_seconds_count{route="/x"} 3
`
	if out.String() != want {
		t.Fatalf("got:\n%s\nwant:\n%s", out.String(), want)
	}
	if h.Count("/x") != 3 || c.Value("x") != 2 {
		t.Fatal("test accessors")
	}
}
