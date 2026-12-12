# Ensure Rails `t.datetime` migrations create PostgreSQL `timestamptz`
# (`timestamp with time zone`) columns instead of naive timestamps.
ActiveSupport.on_load(:active_record_postgresqladapter) do
  self.datetime_type = :timestamptz
end
