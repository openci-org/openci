package main

type BuildRequest struct {
	Repository string
	Branch     string
	HeadSHA    string
	PullNumber int
	ReleaseID  int64
}
