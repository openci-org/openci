package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handlePullRequest(event *github.PullRequestEvent) {
	log.Println("PR:", event.GetAction())
}
