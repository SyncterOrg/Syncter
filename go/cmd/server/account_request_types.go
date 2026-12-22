package main

type accountCodeRequest struct {
	Code string `json:"code"`
}

type accountEmailRequest struct {
	Email string `json:"email"`
}

type accountGenericResponse struct {
	Success         bool   `json:"success"`
	Message         string `json:"message,omitempty"`
	ExpiresIn       int    `json:"expiresIn,omitempty"`
	AlreadyVerified bool   `json:"alreadyVerified,omitempty"`
	Verified        bool   `json:"verified,omitempty"`
	Email           string `json:"email,omitempty"`
}
