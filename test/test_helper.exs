# Postgres tests run when DATABASE_URL points at a throwaway database:
#   DATABASE_URL=postgres://localhost/oracle_runner_test mix test
# They write rows; never point them at a real deployment's database.
if System.get_env("DATABASE_URL") do
  ExUnit.start()
else
  ExUnit.start(exclude: [:db])
end
