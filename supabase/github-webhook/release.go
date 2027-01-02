package main

import (
	"log"

	"github.com/google/go-github/v94/github"
)

func handleRelease(event *github.ReleaseEvent, deliveryID string) {
	repo := event.GetRepo().GetFullName()
	action := event.GetAction()
	if action != "published" {
		log.Println(repo, "Skipping release: action is not published:", action)
		return
	}

	release := event.GetRelease()
	if release == nil {
		log.Println(repo, "Skipping release: missing release data")
		return
	}
	if release.GetDraft() {
		log.Println(repo, "Skipping draft release:", release.GetTagName())
		return
	}

	tag := release.GetTagName()
	id := release.GetID()
	if id <= 0 {
		log.Println(repo, "Skipping release: invalid release ID:", id)
		return
	}
	if tag == "" {
		log.Println(repo, "Skipping release: missing tag name for release ID:", id)
		return
	}

	request := ReleaseBuild{
		BuildRequest: BuildRequest{
			DeliveryID:     deliveryID,
			RepositoryID:   event.GetRepo().GetID(),
			InstallationID: event.GetInstallation().GetID(),
			Repository:     repo,
		},
		Tag:       tag,
		ReleaseID: id,
	}
	handleBuild(request)
}
