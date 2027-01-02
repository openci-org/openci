package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handleRelease(event *github.ReleaseEvent) {
	log.Println("Release:", event.GetAction())
}
