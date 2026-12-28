class GroupClusterMember < Marten::Model
  db_table :group_cluster_members

  field :id, :big_int, primary_key: true, auto: true
  field :cluster, :string, max_size: 64, index: true
  field :group_id, :string, max_size: 32, unique: true
  with_timestamp_fields

  # Returns all group IDs belonging to the same cluster as `group_id`,
  # or `[group_id]` if the group is not linked to any cluster.
  def self.scope_group_ids(group_id : String) : Array(String)
    member = get(group_id: group_id)
    return [group_id] unless member

    cluster_name = member.cluster
    return [group_id] unless cluster_name

    ids = filter(cluster: cluster_name)
      .order(:group_id)
      .pluck(:group_id)
      .compact_map(&.first.as?(String))
    ids.includes?(group_id) ? ids : (ids << group_id)
  end

  def self.cluster_name_for(group_id : String) : String?
    get(group_id: group_id).try(&.cluster)
  end

  def self.group_ids_in_cluster(cluster : String) : Array(String)
    filter(cluster: cluster)
      .order(:group_id)
      .pluck(:group_id)
      .compact_map(&.first.as?(String))
  end

  def self.clusters_map : Hash(String, Array(String))
    grouped = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
    all.order(:cluster, :group_id).each do |row|
      if (cname = row.cluster) && (gid = row.group_id)
        grouped[cname] << gid
      end
    end
    grouped
  end

  def self.link_groups(cluster : String, group_ids : Array(String)) : Tuple(Int32, Int32)
    linked = 0
    moved = 0

    Marten::DB::Connection.default.transaction do
      group_ids.uniq.each do |gid|
        if existing = get(group_id: gid)
          if existing.cluster != cluster
            existing.cluster = cluster
            existing.save!
            moved += 1
          end
        else
          create!(cluster: cluster, group_id: gid)
          linked += 1
        end
      end
    end

    {linked, moved}
  end

  def self.unlink_groups(group_ids : Array(String)) : Array(Tuple(String, String))
    removed = [] of Tuple(String, String)

    Marten::DB::Connection.default.transaction do
      group_ids.uniq.each do |gid|
        if existing = get(group_id: gid)
          prev_cluster = existing.cluster || ""
          existing.delete
          removed << {gid, prev_cluster}
        end
      end
    end

    removed
  end
end
