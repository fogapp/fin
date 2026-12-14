# typed: strict

module AccountGroups
  # Puts the household's groups in the given order. The list must name every
  # group exactly once, so a client working from a stale list gets a 422
  # instead of silently interleaving with a group it never saw.
  class Reorder
    extend T::Sig

    class Mismatch < StandardError; end

    sig { params(ids: T::Array[String]).returns(T::Array[AccountGroup]) }
    def self.call(ids)
      groups = AccountGroup.all.to_a
      unless ids.uniq.size == ids.size && ids.sort == groups.map(&:id).sort
        raise Mismatch, "ids must list every account group exactly once"
      end

      by_id = groups.index_by(&:id)
      AccountGroup.transaction do
        ids.each_with_index do |id, position|
          group = by_id.fetch(id)
          group.update!(position: position) if group.position != position
        end
      end
      ids.map { |id| by_id.fetch(id) }
    end
  end
end
