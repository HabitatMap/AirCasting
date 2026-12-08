module ThresholdAlerts
  # Serialises every write to one user's threshold alerts: the v3 replace and
  # the legacy create and delete. Without it a legacy save landing inside a
  # replace either breaks the replace (500) or is silently undone by it.
  #
  # Call inside a transaction. SET LOCAL and the xact lock both end with it,
  # so neither leaks onto a pooled connection.
  module UserLock
    # 0x54414C52 == "TALR", so a user id cannot collide with another advisory
    # lock in the cluster (the mobile ingester uses "MEAS").
    NAMESPACE = 0x54414C52

    # Two saves from the same user at once is a double tap, not real
    # contention; anything longer than this is a stuck transaction. Raises
    # ActiveRecord::LockWaitTimeout.
    TIMEOUT = '3s'.freeze

    def self.acquire!(user)
      connection = ActiveRecord::Base.connection
      connection.execute("SET LOCAL lock_timeout = '#{TIMEOUT}'")
      connection.execute("SELECT pg_advisory_xact_lock(#{NAMESPACE}, #{user.id.to_i})")
    end
  end
end
