# frozen_string_literal: true

require_relative '../../../step/base'

module Engine
  module Game
    module G1887
      module Step
        # A merger that passed the vote: the proposer chooses which of the
        # two charters survives (standard Choose buttons), then the merger is
        # carried out (Game#perform_merge!)
        class MergeSurvivor < Engine::Step::Base
          def actions(entity)
            return [] if !active? || entity != current_entity

            %w[choose]
          end

          def round_state
            { survivor_choice: nil }
          end

          def active?
            !@round.survivor_choice.nil?
          end

          def active_entities
            active? ? [@round.survivor_choice[:proposer]] : []
          end

          def description
            'Choose the Surviving Charter'
          end

          def choice_name
            choice = @round.survivor_choice
            "#{choice[:a].name}+#{choice[:b].name}: which charter survives?"
          end

          def choices
            choice = @round.survivor_choice
            [choice[:a], choice[:b]].to_h do |c|
              limit = @game.class::STATION_LIMIT.fetch(c.id)
              ["keep:#{c.id}", "Keep #{c.name} (#{limit} station tokens)"]
            end
          end

          def process_choose(action)
            choice = @round.survivor_choice
            raise GameError, "It is #{choice[:proposer].name}'s choice" unless action.entity == choice[:proposer]

            survivor = [choice[:a], choice[:b]].find { |c| action.choice == "keep:#{c.id}" }
            raise GameError, 'Choose one of the two charters' unless survivor

            retired = survivor == choice[:a] ? choice[:b] : choice[:a]
            @round.survivor_choice = nil
            @game.perform_merge!(choice[:proposer], survivor, retired)
          end
        end
      end
    end
  end
end
