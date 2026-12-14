package llm

import (
	"context"
	"sync"
	"time"

	"github.com/Azure/azure-sdk-for-go/sdk/azcore/policy"
	"github.com/Azure/azure-sdk-for-go/sdk/azidentity"
)

// CognitiveServicesScope is the Entra ID scope of Azure OpenAI and Azure AI
// Foundry.
const CognitiveServicesScope = "https://cognitiveservices.azure.com/.default"

// EntraToken signs requests with Microsoft Entra ID: a managed identity or
// workload identity in Azure, environment credentials (AZURE_CLIENT_ID,
// AZURE_TENANT_ID, AZURE_CLIENT_SECRET), or `az login` on a developer
// machine. Tokens are reused until shortly before they expire.
type EntraToken struct {
	cred  *azidentity.DefaultAzureCredential
	scope string

	mu      sync.Mutex
	token   string
	expires time.Time
}

// NewEntraToken returns a token source for scope (CognitiveServicesScope
// when empty).
func NewEntraToken(scope string) (*EntraToken, error) {
	cred, err := azidentity.NewDefaultAzureCredential(nil)
	if err != nil {
		return nil, err
	}
	if scope == "" {
		scope = CognitiveServicesScope
	}
	return &EntraToken{cred: cred, scope: scope}, nil
}

// Token returns a valid bearer token.
func (e *EntraToken) Token(ctx context.Context) (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.token != "" && time.Until(e.expires) > 5*time.Minute {
		return e.token, nil
	}
	tok, err := e.cred.GetToken(ctx, policy.TokenRequestOptions{Scopes: []string{e.scope}})
	if err != nil {
		return "", err
	}
	e.token, e.expires = tok.Token, tok.ExpiresOn
	return e.token, nil
}
