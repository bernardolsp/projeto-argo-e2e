package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestAPIDataReportsVersion(t *testing.T) {
	response := httptest.NewRecorder()
	handleAPIData(response, httptest.NewRequest(http.MethodGet, "/api/data", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("GET /api/data returned %d", response.Code)
	}
	var data struct {
		Version string `json:"version"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &data); err != nil {
		t.Fatal(err)
	}
	if data.Version != version {
		t.Fatalf("version = %q, want %q", data.Version, version)
	}
}
