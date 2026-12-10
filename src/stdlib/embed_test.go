package stdlib

import (
	"strings"
	"testing"
)

// A region is blank lines, the rest is untouched, and every line keeps its number.
func TestSeedCutBlanksARegionAndKeepsLines(t *testing.T) {
	src := "a\n\t# zerg0: skip — why\nb\n\t# zerg0: end\nc\n"
	got := SeedCut(src)
	if got != "a\n\n\n\nc\n" {
		t.Fatalf("SeedCut = %q", got)
	}
}

// A skip with no end runs to the end of the file.
func TestSeedCutRunsAnOpenRegionToTheEnd(t *testing.T) {
	got := SeedCut("a\n# zerg0: skip\nb\nc")
	if got != "a\n\n\n" {
		t.Fatalf("SeedCut = %q", got)
	}
}

// What the seed reads of io is the module without its regions: none of the File surface.
func TestSourceIsTheTreeTheSeedReads(t *testing.T) {
	src, ok := Source("io")
	if !ok {
		t.Fatal("no io module")
	}
	if strings.Contains(src, "pub struct File") || strings.Contains(src, SeedSkip) {
		t.Fatal("the seed's io still holds a region")
	}
	if !strings.Contains(src, "pub fn println") {
		t.Fatal("the seed's io lost what precedes its regions")
	}
	if strings.Count(src, "\n") != strings.Count(string(must(files.ReadFile("io.zg"))), "\n") {
		t.Fatal("the cut moved a line")
	}
}

func must(b []byte, err error) []byte {
	if err != nil {
		panic(err)
	}
	return b
}
