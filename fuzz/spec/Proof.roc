import star.Solve

# Run the suite claim under roc test too. The native suite adds certificate
# checking and keeps the solver evidence for each named claim.
Proof := [].{
	check : Solve.ProofTarget(v) -> Bool
	check = |config| {
		result = Solve.prove_within(config.vars, config.claim, config.budget)
		match result {
			Ok(Proved) => True
			other => crash "${config.name}: ${Str.inspect(other)}"
		}
	}
}
