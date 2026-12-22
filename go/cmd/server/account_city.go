package main

import (
	"log"
	"net"
	"os"
	"strings"

	"github.com/oschwald/maxminddb-golang"
)

// cityDatabase is the lookup part of an MMDB reader. Tests pass a fake.
type cityDatabase interface {
	Lookup(ip net.IP, result any) error
}

// mmdbCityRecord reads only the English city name from a DB-IP Lite city record.
type mmdbCityRecord struct {
	City struct {
		Names map[string]string `maxminddb:"names"`
	} `maxminddb:"city"`
}

// mmdbCityResolver looks up device cities in a DB-IP Lite city database.
type mmdbCityResolver struct {
	db cityDatabase
}

func (r mmdbCityResolver) CityFor(ip string) string {
	parsed := net.ParseIP(ip)
	if parsed == nil {
		return ""
	}
	var record mmdbCityRecord
	if err := r.db.Lookup(parsed, &record); err != nil {
		return ""
	}
	return record.City.Names["en"]
}

// openCityResolver opens the database named by GEOIP_CITY_DB. Without it, or when
// the file cannot be opened, device cities stay empty. The error is not logged
// with its detail, because it can name the file path.
func openCityResolver() cityResolver {
	path := strings.TrimSpace(os.Getenv("GEOIP_CITY_DB"))
	if path == "" {
		return noCityResolver{}
	}
	db, err := maxminddb.Open(path)
	if err != nil {
		log.Printf("GEOIP_CITY_DB could not be opened; device cities stay empty")
		return noCityResolver{}
	}
	return mmdbCityResolver{db: db}
}
