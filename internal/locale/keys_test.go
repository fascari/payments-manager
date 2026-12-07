package locale

import (
	"go/ast"
	"go/parser"
	"go/token"
	"maps"
	"slices"
	"strconv"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestKeys_ShouldMatchBothCatalogs(t *testing.T) {
	declared := declaredKeys(t)
	english, err := english()
	require.NoError(t, err)
	portuguese, err := portuguese()
	require.NoError(t, err)

	require.NotEmpty(t, declared)
	require.Equal(t, declared, slices.Sorted(maps.Keys(english)))
	require.Equal(t, declared, slices.Sorted(maps.Keys(portuguese)))
}

func declaredKeys(t *testing.T) []string {
	t.Helper()
	file, err := parser.ParseFile(token.NewFileSet(), "keys.go", nil, 0)
	require.NoError(t, err)
	var keys []string
	for _, decl := range file.Decls {
		gen, ok := decl.(*ast.GenDecl)
		if !ok || gen.Tok != token.CONST {
			continue
		}
		for _, spec := range gen.Specs {
			for _, value := range spec.(*ast.ValueSpec).Values {
				text, err := strconv.Unquote(value.(*ast.BasicLit).Value)
				require.NoError(t, err)
				keys = append(keys, text)
			}
		}
	}
	slices.Sort(keys)
	return keys
}
