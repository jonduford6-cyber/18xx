# frozen_string_literal: true

require_relative '../../../step/reduce_tokens'

module Engine
  module Game
    module G1887
      module Step
        # 11.3.4: a merged Railway over its charter's station limit removes
        # tokens of its president's choice. The shared ReduceTokens step (its
        # remove-token action and map clicks); the limit is per charter
        # instead of one game-wide LIMIT_TOKENS_AFTER_MERGER.
        # The retired charter's tokens are swapped to the survivor first
        # (absorb_tokens!), so the survivor counts and removes only its own
        # tokens: the retired charter has none left on the map.
        class MergeTokens < Engine::Step::ReduceTokens
          def limit(corporation = surviving)
            @game.class::STATION_LIMIT.fetch(corporation.id)
          end

          def description
            "Remove station tokens (limit #{limit})"
          end

          # Only the survivor's own tokens count: more than its limit, or two
          # in one hex
          def tokens_above_limits?(surviving, _others = nil)
            hexes = surviving.tokens.select(&:used).map(&:hex)
            hexes.uniq.size != hexes.size || hexes.size > limit(surviving)
          end

          # Every token the retired charter has on the map becomes the
          # survivor's (where both had one, the survivor's was removed first:
          # remove_duplicate_tokens); its unused tokens join the survivor's
          # unused ones. Nothing is trimmed here.
          def absorb_tokens!(surviving, others)
            used, unused = surviving.tokens.partition(&:used)
            others_tokens(others).each do |token|
              new_token = Engine::Token.new(surviving, price: 0)
              if token.used && token.hex
                token.swap!(new_token, check_tokenable: false)
                used << new_token
              else
                unused << new_token
              end
            end
            surviving.tokens.clear
            surviving.tokens.concat(used + unused.sort_by(&:price))
            @game.graph.clear_graph_for(surviving)
          end

          # The survivor removes only its own tokens
          def process_remove_token(action)
            city_tokens = action.city.tokens.size
            slot = action.slot
            token = slot < city_tokens ? action.city.tokens[slot] : action.city.extra_tokens[slot - city_tokens]
            raise GameError, "#{action.entity.name} has no token there" if !token || token.corporation != action.entity

            super
          end

          # Once at or below the limit: the survivor keeps its tokens on the
          # map, and unused ones up to the limit
          def move_tokens_to_surviving(surviving, _others = [], **_kwargs)
            used, unused = surviving.tokens.partition(&:used)
            raise GameError, 'Used token above limit' if used.size > limit(surviving)

            surviving.tokens.clear
            surviving.tokens.concat((used + unused.sort_by(&:price)).first(limit(surviving)))
            @game.graph.clear_graph_for(surviving)
            []
          end
        end
      end
    end
  end
end
