package main

import (
	"context"
	"log"
	"net/http"
	"os"

	"github.com/jackc/pgx/v5/pgxpool"
)

func main() {
	secret := os.Getenv("GITHUB_WEBHOOK_SECRET")
	if secret == "" {
		log.Fatal("GITHUB_WEBHOOK_SECRET is required")
	}

	ctx := context.Background()
	pool, err := pgxpool.New(ctx, os.Getenv("SUPABASE_DB_URL"))
	if err != nil {
		log.Fatal("Invalid database settings")
	}

	err = pool.Ping(ctx)
	if err != nil {
		log.Fatal("Could not connect to PostgreSQL")
	}
	log.Println("Connected to PostgreSQL")

	var number int
	err = pool.QueryRow(ctx, "SELECT 1").Scan(&number)
	if err != nil {
		log.Fatal(err)
	}
	log.Println(number)

	http.HandleFunc("POST /functions/v1/github-webhook", handleWebhook(secret))

	err = http.ListenAndServe("127.0.0.1:9000", nil)
	pool.Close()
	log.Fatal(err)
}
