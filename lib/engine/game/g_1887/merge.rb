# frozen_string_literal: true

module Engine
  module Game
    module G1887
      # Mergers: only Railways merge, in a Merger Round after each Operating
      # Round set once the first 4-train has been bought. A player proposes
      # two Railways (Step::MergeProposal), the holders vote
      # (Step::MergeVote, decide_vote!), and if it passes the proposer
      # chooses the charter that survives (Step::MergeSurvivor), then
      # perform_merge! carries it out. The unpaired choices
      # (Step::MergeChoices), surplus station tokens (Step::MergeTokens) and
      # trains over the limit (Step::DiscardTrain) follow as steps of the
      # Merger Round.
      module Merge
        # A Railway's station limit (its charter's tokens)
        STATION_LIMIT = { 'BAGS' => 3, 'BAWR' => 3, 'BBNW' => 3, 'SFW' => 4, 'ANW' => 4, 'BAP' => 3, 'ER' => 3 }.freeze

        # Certificate units: a Railway's 10%, a Construction Company's or
        # Finance House's 20%; a president's certificate is two
        def unit_percent(corporation)
          tier(corporation) == 2 ? 10 : 20
        end

        def units_of(holder, corporation)
          holder.shares_of(corporation).sum { |s| s.percent.div(unit_percent(corporation)) }
        end

        # The first Merger Round follows the Operating Round set in which
        # the first 4-train was bought
        def mergers_allowed?
          @phase.available?('4')
        end

        # A Railway that may be put to a merger: floated, on the market, has
        # operated at least once; not BAWR while its exchange certificates
        # wait (10.4)
        def merge_ready?(corporation)
          tier(corporation) == 2 && corporation.floated? && !corporation.retired && on_market?(corporation) &&
            completed_operating_turn?(corporation) &&
            (corporation.id != 'BAWR' || held_back_bawr.empty?)
        end

        # The holders a player answers for: himself, the corporations at the
        # top of whose chain he is, and Lombard Street if he owns it
        def player_holders(player)
          [player] + @corporations.select { |c| !c.closed? && top_player(c) == player } +
            (lombard&.owner == player ? [lombard] : [])
        end

        # A player's units in two companies (not counting a company's own
        # treasury)
        def player_units(player, a, b)
          player_holders(player).sum do |h|
            (h == a ? 0 : units_of(h, a)) + (h == b ? 0 : units_of(h, b))
          end
        end

        # The two Railways' station tokens are joined by track: a continuous
        # path along the tiles' own paths from a city holding one Railway's
        # token to a city holding the other's. Cities filled by other
        # companies' tokens do not block this check; an off-board location
        # is never passed through.
        def tokens_connected?(a, b)
          starts = a.tokens.select(&:used).map(&:city).compact
          targets = b.tokens.select(&:used).map(&:city).compact.to_h { |c| [c, true] }
          return false if starts.empty? || targets.empty?

          seen = starts.to_h { |c| [c, true] }
          queue = starts.dup
          until queue.empty?
            node = queue.shift
            return true if targets[node]
            next if !starts.include?(node) && node.offboard?

            node.paths.each do |node_path|
              node_path.walk do |path|
                path.nodes.each do |other|
                  next if seen[other]

                  seen[other] = true
                  queue << other
                end
              end
            end
          end
          false
        end

        # Railway pairs that may be proposed in this Merger Round: both ready,
        # neither merged this round, the pair not rejected this round, their
        # tokens joined by track
        def merger_round_pairs
          return [] unless mergers_allowed?

          merged = @round.respond_to?(:merged) ? @round.merged : []
          rejected = @round.respond_to?(:rejected) ? @round.rejected : []
          @corporations.select { |c| merge_ready?(c) && !merged.include?(c) }
                       .combination(2).to_a
                       # (one parameter: in the browser's Ruby, reject does not split a pair into a and b)
                       .reject { |pair| rejected.any? { |done| done.map(&:name).sort == pair.map(&:name).sort } }
                       .select { |pair| tokens_connected?(pair[0], pair[1]) }
        end

        # [choice, label, a, b] for the player's proposals: he holds at least
        # one share of either Railway (himself, through a corporation at the
        # top of whose chain he is, or Lombard Street), and the merger is
        # legal
        def proposal_options(player)
          merger_round_pairs.filter_map do |a, b|
            next unless player_units(player, a, b).positive?
            next unless merge_legal?(player, a, b)

            ["propose:#{a.id}:#{b.id}", "Propose #{a.name}+#{b.name}", a, b]
          end
        end

        # Someone would hold the president's certificate (at least two new
        # shares), and nobody would end with more than 60% control of the
        # merged Railway
        def merge_legal?(proposer, a, b)
          plan = merge_plan(proposer, a, b)
          plan[:president] && control_after_ok?(plan[:rows], a)
        end

        # The control each player or Lombard Street would have of the merged
        # Railway (the new shares of every holder in its chain)
        def control_after(rows, corporation)
          totals = Hash.new(0)
          rows.each do |holder, units|
            actor = control_actor(holder)
            totals[actor] += units.div(2) * unit_percent(corporation) if actor
          end
          totals
        end

        def control_after_ok?(rows, corporation)
          control_after(rows, corporation).values.all? { |percent| percent <= self.class::CONTROL_LIMIT }
        end

        # Voting blocks, clockwise from the proposer: each player's own
        # units, then each corporation he answers for (cast by him), then
        # Lombard Street if he owns it. A company's own treasury (its unsold
        # shares) does not vote; the bank pool votes last
        # (pool_vote, decide_vote!).
        def vote_blocks(proposer, a, b)
          clockwise_from(proposer).flat_map do |player|
            player_holders(player).filter_map do |h|
              n = (h == a ? 0 : units_of(h, a)) + (h == b ? 0 : units_of(h, b))
              [player, h, n] if n.positive?
            end
          end
        end

        # The bank pool votes yes if its units would become certificates of
        # higher total value, no if lower, and abstains if equal
        def pool_vote(a, b)
          units = merge_units(share_pool, a, b)
          return [nil, 0] if units.zero?

          before = (units_of(share_pool, a) * a.share_price.price) + (units_of(share_pool, b) * b.share_price.price)
          after = units.div(2) * merge_price(a, b).price
          return [:yes, units] if after > before
          return [:no, units] if after < before

          [:abstain, units]
        end

        # After the last block, the pool votes; more yes than no passes (a
        # tie fails) and the proposer chooses the charter that survives
        # (Step::MergeSurvivor); otherwise the pair is rejected for this
        # round
        def decide_vote!
          proposal = @round.proposal
          a = proposal[:a]
          b = proposal[:b]
          yes = @round.votes_yes
          no = @round.votes_no
          pool, pool_votes = pool_vote(a, b)
          yes += pool_votes if pool == :yes
          no += pool_votes if pool == :no
          passed = yes > no
          pool_text = pool ? "pool: #{pool}" : 'pool: none'
          @log << "-- Vote on #{a.name}+#{b.name}: #{yes} yes, #{no} no (#{pool_text}): " \
                  "#{passed ? 'passed' : 'failed'} --"
          @round.proposal = nil
          if passed
            @round.merged.concat([a, b])
            @round.survivor_choice = proposal
          else
            @round.rejected << [a, b]
          end
        end

        # The player at the top of a company's chain (Lombard Street's owner
        # when Lombard Street is at the top)
        def top_player(corporation)
          actor = control_actor(corporation)
          actor&.minor? ? actor.owner : actor
        end

        # Holders in pairing order: the proposer's top player, the other
        # players clockwise, corporations by descending price (11.1), Lombard
        # Street, the bank pool. The two predecessors' treasuries are counted
        # apart (their certificates stay in the merged treasury).
        def merge_order(proposer, a, b)
          first = top_player(proposer)
          players = clockwise_from(first&.player? ? first : nil)
          corps = @corporations.reject { |c| c.closed? || [a, b].include?(c) }
                               .select { |c| (units_of(c, a) + units_of(c, b)).positive? }
          players + corps.sort + [lombard].compact + [share_pool]
        end

        def merge_units(holder, a, b)
          units_of(holder, a) + units_of(holder, b)
        end

        def merge_plan(proposer, a, b)
          rows = merge_order(proposer, a, b).map { |h| [h, merge_units(h, a, b)] }
          rows = rows.reject { |row| row[1].zero? }
          treasury = merge_units(a, a, b) + merge_units(b, a, b)
          { rows: rows, treasury: treasury, president: merge_president(proposer, rows) }
        end

        # The president: the holder (player, corporation or Lombard Street,
        # never the bank pool) with the most new shares, at least two (the
        # president's certificate). On a tie the proposer if he is tied,
        # otherwise the first tied holder after him in turn order (each
        # player followed by the corporations and Lombard Street he answers
        # for). nil if nobody would hold two new shares.
        def merge_president(proposer, rows)
          shares = rows.reject { |h, _| h == share_pool }.to_h.transform_values { |u| u.div(2) }
          most = shares.values.max.to_i
          return if most < 2

          tied = shares.select { |_, n| n == most }.keys
          order = turn_order_from(proposer).flat_map { |p| player_holders(p) }
          order.find { |h| tied.include?(h) } || tied.first
        end

        # The space whose price is nearest the two prices added together
        # (every price appears once on 1887's market); exactly between two,
        # the lower
        def merge_price(a, b)
          total = a.share_price.price + b.share_price.price
          stock_market.market.flatten.compact.min_by { |sp| [(sp.price - total).abs, sp.price] }
        end

        def perform_merge!(proposer, survivor, retired)
          plan = merge_plan(proposer, survivor, retired)
          raise GameError, "Nobody would hold #{survivor.name}'s president's certificate" unless plan[:president]

          prices = [survivor, retired].map { |c| c.share_price.price }
          @log << "-- #{proposer.name} merges #{survivor.name} and #{retired.name}: #{survivor.name} keeps its charter --"

          merge_assets!(survivor, retired)
          merge_certificates!(survivor, retired, plan)
          new_price = merge_price(survivor, retired)
          stock_market.move(survivor, new_price.coordinates, force: true)
          survivor.share_price.corporations.delete(survivor)
          survivor.share_price.corporations << survivor # the bottom of its stack
          @log << "#{survivor.name}'s share price moves to #{format_currency(new_price.price)} " \
                  "(nearest to #{prices.map { |p| format_currency(p) }.join(' + ')} = #{format_currency(prices.sum)})"
          merge_tokens!(survivor, retired)
          retire!(retired)
          merge_unpaired!(survivor, plan)
          held = survivor.shares.map(&:corporation).uniq - [survivor]
          held.each { |c| check_presidency(c) }
          recheck_operating_order
        end

        # Cash, trains, privates and the certificates held in other companies
        def merge_assets!(survivor, retired)
          retired.spend(retired.cash, survivor) if retired.cash.positive?
          retired.trains.dup.each { |t| buy_train(survivor, t, :free) }
          retired.companies.dup.each do |company|
            retired.companies.delete(company)
            company.owner = survivor
            survivor.companies << company
          end
          retired.shares.reject { |s| [survivor, retired].include?(s.corporation) }.each do |share|
            share_pool.transfer_shares(share.to_bundle, survivor, allow_president_change: false)
          end
        end

        # Every two units of a holder become one new certificate; the
        # president (merge_president) takes the president's certificate
        def merge_certificates!(survivor, retired, plan)
          [survivor, retired].each do |corp|
            corp.share_holders.keys.each do |holder| # all certificates back to their own treasury
              holder.shares_of(corp).dup.each do |share|
                share_pool.transfer_shares(share.to_bundle, corp, allow_president_change: false) unless share.owner == corp
              end
            end
          end
          ordinary = survivor.shares_of(survivor).reject(&:president)
          plan[:rows].each do |holder, units|
            count = units.div(2)
            if holder == plan[:president]
              share_pool.transfer_shares(survivor.presidents_share.to_bundle, holder, allow_president_change: false)
              survivor.owner = holder
              count -= 2
            end
            ordinary.shift(count).each { |s| share_pool.transfer_shares(s.to_bundle, holder, allow_president_change: false) }
            @log << "#{holder.name} receives #{units.div(2) * unit_percent(survivor)}% of #{survivor.name}" \
                    "#{units.odd? ? ' and has an unpaired certificate' : ''}"
          end
          @log << "#{plan[:president].name} becomes the president of #{survivor.name}"
        end

        # The standard token merger (as 1828, 1867): where both have a token
        # in the same city the survivor's is removed and the retired
        # charter's becomes the survivor's; every other token of the retired
        # charter becomes the survivor's too. Over its station limit (or with
        # two tokens in one hex) the survivor's president then removes its
        # own tokens (Step::MergeTokens, the shared ReduceTokens step)
        def merge_tokens!(survivor, retired)
          step = @round.steps.find { |s| s.is_a?(G1887::Step::MergeTokens) }
          shared = survivor.tokens.select(&:used).map(&:city) & retired.tokens.select(&:used).map(&:city)
          shared.each do |city|
            @log << "#{survivor.name} and #{retired.name} both have a token in #{city.hex.id}: one stays, #{survivor.name}'s"
          end
          step.remove_duplicate_tokens(survivor, [retired])
          step.absorb_tokens!(survivor, [retired])
          if step.tokens_above_limits?(survivor)
            @round.corporations_removing_tokens = [survivor]
            excess = [survivor.tokens.count(&:used) - STATION_LIMIT.fetch(survivor.id), 1].max
            @log << "#{survivor.name} must remove #{excess} station token#{excess == 1 ? '' : 's'}"
          else
            step.move_tokens_to_surviving(survivor)
          end
        end

        # The retired charter leaves the board: its certificates, marker,
        # tokens and treasury. It may be started again (restartable_railways).
        def retire!(corporation)
          corporation.share_price&.corporations&.delete(corporation)
          corporation.retire!
          (@completed_operating_turns ||= []).delete(corporation)
          @log << "#{corporation.name} is retired; its certificates and marker leave the game"
        end

        # Unpaired units: the predecessors' treasury is credited half the
        # price; the bank pool's is discarded; the others choose
        # (Step::MergeChoices) in stock market order
        def merge_unpaired!(survivor, plan)
          half = survivor.share_price.price.div(2)
          if plan[:treasury].odd?
            @bank.spend(half, survivor)
            @log << "#{survivor.name} receives #{format_currency(half)} for the unpaired certificate in its treasury"
          end
          holders = plan[:rows].select { |_, u| u.odd? }.map(&:first)
          @log << 'The unpaired certificate in the bank pool is discarded' if holders.delete(share_pool)
          corps = holders.select(&:corporation?).sort
          players = @players.select { |p| holders.include?(p) }
          rest = holders - corps - players

          # certificates nobody received go to the bank pool (the merged
          # treasury keeps only its own pairs and its unpaired unit); unpaired
          # holders who buy take theirs from there
          kept = plan[:treasury].div(2) + (plan[:treasury] % 2)
          spare = survivor.shares_of(survivor).reject(&:president).drop(kept)
          spare.each { |s| share_pool.transfer_shares(s.to_bundle, share_pool, allow_president_change: false) }
          @log << "#{spare.sum(&:percent)}% of #{survivor.name} that nobody received goes to the bank pool" unless spare.empty?
          @round.merge_spare = spare.size
          @round.merge_unpaired = (corps + players + rest).map { |h| [h, survivor] }
        end
      end
    end
  end
end
