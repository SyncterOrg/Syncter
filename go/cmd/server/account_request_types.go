package main

type accountCodeRequest struct {
	Code string `json:"code"`
}

type accountEmailRequest struct {
	Email string `json:"email"`
}

type accountGenericResponse struct {
	Success   bool `json:"success"`
	ExpiresIn int  `json:"expiresIn,omitempty"`
}
