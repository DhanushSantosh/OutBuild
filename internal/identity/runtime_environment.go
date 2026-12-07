package identity

// RuntimeEnvironment passes a project's resolved signer to a provider child.
// os/exec uses the last value for duplicate environment variables.
func RuntimeEnvironment(env []string, projectID, actor string) []string {
	if projectID == "" || actor == "" {
		return env
	}
	return append(env,
		"OUTBUILD_PROJECT_ID="+projectID, "OUTBUILD_AGENT_ID="+actor, "OUTBUILD_ACTOR="+actor,
		"AGENT_COMMS_PROJECT_ID="+projectID, "AGENT_COMMS_AGENT_ID="+actor, "AGENT_COMMS_ACTOR="+actor,
	)
}
