package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"strings"

	"github.com/google/go-github/v94/github"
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
	pool.Close()
	if err != nil {
		log.Fatal(err)
	}
	log.Println(number)

	http.HandleFunc("POST /functions/v1/github-webhook", func(w http.ResponseWriter, r *http.Request) {
		signature := r.Header.Get(github.SHA256SignatureHeader)
		if !strings.HasPrefix(signature, "sha256=") {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		body, err := github.ValidatePayload(r, []byte(secret))
		if err != nil {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}

		event, err := github.ParseWebHook(github.WebHookType(r), body)
		if err != nil {
			w.WriteHeader(http.StatusBadRequest)
			return
		}

		deliveryID := github.DeliveryID(r)
		switch e := event.(type) {
		case *github.PushEvent:
			handlePush(e, deliveryID)
		case *github.PullRequestEvent:
			handlePullRequest(e, deliveryID)
		case *github.ReleaseEvent:
			handleRelease(e, deliveryID)
		default:
			log.Printf("%T", event)
		}

		w.WriteHeader(http.StatusNoContent)
	})
	err = http.ListenAndServe("127.0.0.1:9000", nil)
	log.Fatal(err)
}
