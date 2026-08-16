package main

import (
	"log"
	"net/http"
	"os"

	"github.com/SyncterOrg/Syncter/go/tests/oauthmock"
)

func main() {
	address := os.Getenv("OAUTH_MOCK_ADDRESS")
	if address == "" {
		address = ":8081"
	}
	log.Printf("OAuth mock listening on %s", address)
	log.Fatal(http.ListenAndServe(address, oauthmock.NewServer().Handler()))
}
