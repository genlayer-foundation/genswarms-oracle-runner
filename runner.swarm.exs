# genswarms-oracle-runner swarm.
#
# Evaluated by OracleRunner.Application after it has booted the runtime (database,
# signer, GenLayer client), so every object gets live handles rather than env strings.
# To change the shape (add an evidence-finder agent, a chat bridge as a notify sink,
# your own owner object) edit OracleRunner.SwarmConfig or post-process the map here.
#
#   objects: oracle_owner, oracle_router, oracle_shard_0..N-1, oracle_source_check,
#            oracle_health

OracleRunner.SwarmConfig.build(OracleRunner.Runtime.get())
