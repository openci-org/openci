package main

type BuildRequest struct {
	Repository string
	Branch     string
	HeadBranch string
	HeadSHA    string
	PullNumber int
	ReleaseID  int64
}
