# frozen_string_literal: true

# Profile refresh: the skills list was reviewed (Tim ran it past another
# tool and brought back its review, 2026-12-14) and config/profile_skills.yml
# is the new list: sixteen categories where there were eleven, skills
# renamed to what the trade calls them, and some taken off. This moves what
# performers had already chosen, so that nothing anyone chose leaves their
# profile:
#
# - a skill with a place on the new list goes there, under its new name
#   (MOVES);
# - a skill with no place on it becomes the performer's own, in the same
#   words (OWN), so their profile says what it said;
# - where that would give one profile the same skill twice (Storytelling
#   and Aerial Silks were each in two categories; Singing (Pop) and Singing
#   (Rock) are now one), the one placed earlier stays.
#
# A skill's place in the performer's own order is never changed, so their
# first eight are who they were. Every other row is left alone, which also
# makes a second run change nothing: after the first, no row is filed where
# this looks. The lists are here, not read from the app, because the app's
# list will change again and this must not.
class ProfileSkillsTakeTheReviewedList < ActiveRecord::Migration[8.1]
  class Skill < ActiveRecord::Base
    self.table_name = "profile_skills"
  end

  OWN_CATEGORY = "your_own"

  # [old category, old name] => [new category, new name]
  MOVES = {
    [ "accents_dialects", "Southern American" ] => [ "accents_dialects", "Southern US" ],
    [ "accents_dialects", "Texas" ] => [ "accents_dialects", "Texan" ],
    [ "accents_dialects", "California Valley" ] => [ "accents_dialects", "California / Valley" ],
    [ "accents_dialects", "Spanish (Spain)" ] => [ "accents_dialects", "Castilian Spanish" ],
    [ "accents_dialects", "Indian" ] => [ "accents_dialects", "Indian English" ],
    [ "dance_styles", "Ballroom" ] => [ "dance_styles", "Ballroom (Standard)" ],
    [ "dance_styles", "Latin" ] => [ "dance_styles", "Latin Ballroom" ],
    [ "dance_styles", "Swing" ] => [ "dance_styles", "Swing / Lindy Hop" ],
    [ "dance_styles", "Tango" ] => [ "dance_styles", "Argentine Tango" ],
    [ "dance_styles", "Aerial Silks" ] => [ "circus_physical", "Aerial Silks" ],
    [ "dance_styles", "Pole Dancing" ] => [ "dance_styles", "Pole Dance" ],
    [ "dance_styles", "Breakdancing" ] => [ "dance_styles", "Breaking" ],
    [ "musical_instruments", "Bass Guitar" ] => [ "musical_instruments", "Electric Bass" ],
    [ "musical_instruments", "Drums" ] => [ "musical_instruments", "Drum Kit" ],
    [ "musical_instruments", "Double Bass" ] => [ "musical_instruments", "Upright Bass" ],
    [ "musical_instruments", "Keyboard/Synth" ] => [ "musical_instruments", "Keyboard / Synth" ],
    [ "voice_types", "Beatbox" ] => [ "singing", "Beatboxing" ],
    [ "voice_types", "Character Voices" ] => [ "voice_work", "Character Voices" ],
    [ "voice_types", "Singing (Pop)" ] => [ "singing", "Pop / Rock" ],
    [ "voice_types", "Singing (Rock)" ] => [ "singing", "Pop / Rock" ],
    [ "voice_types", "Singing (Jazz)" ] => [ "singing", "Jazz (Singing)" ],
    [ "voice_types", "Singing (Classical)" ] => [ "singing", "Classical / Opera" ],
    [ "voice_types", "Singing (Musical Theatre)" ] => [ "singing", "Musical Theater" ],
    [ "voice_types", "Rapping/MC" ] => [ "singing", "Rap" ],
    [ "comedy_styles", "Clowning" ] => [ "technical_skills", "Clowning" ],
    [ "magic_illusion", "Pickpocketing" ] => [ "magic_illusion", "Theatrical Pickpocketing" ],
    [ "circus_physical", "Aerial Hoop/Lyra" ] => [ "circus_physical", "Aerial Hoop / Lyra" ],
    [ "circus_physical", "Partner Acrobatics" ] => [ "circus_physical", "Partner Acrobatics / Hand-to-Hand" ],
    [ "combat_movement", "Stage Combat (Broadsword)" ] => [ "combat_movement", "Stage Combat (Two-Handed Sword / Broadsword)" ],
    [ "combat_movement", "Stage Combat (Quarterstaff)" ] => [ "combat_movement", "Stage Combat (Staff / Quarterstaff)" ],
    [ "combat_movement", "Martial Arts (Karate)" ] => [ "combat_movement", "Karate" ],
    [ "combat_movement", "Martial Arts (Kung Fu)" ] => [ "combat_movement", "Kung Fu" ],
    [ "combat_movement", "Martial Arts (Taekwondo)" ] => [ "combat_movement", "Taekwondo" ],
    [ "combat_movement", "Martial Arts (Judo)" ] => [ "combat_movement", "Judo" ],
    [ "combat_movement", "Martial Arts (Brazilian Jiu-Jitsu)" ] => [ "combat_movement", "Brazilian Jiu-Jitsu" ],
    [ "technical_skills", "Commedia dell'arte" ] => [ "technical_skills", "Commedia dell'Arte" ],
    [ "technical_skills", "Physical Theatre" ] => [ "technical_skills", "Physical Theater" ],
    [ "technical_skills", "Devised Theatre" ] => [ "technical_skills", "Devised Theater" ],
    [ "technical_skills", "Ventriloquism" ] => [ "magic_illusion", "Ventriloquism" ],
    [ "technical_skills", "Storytelling" ] => [ "comedy_styles", "Storytelling" ],
    [ "special_skills", "Driving (Manual)" ] => [ "sports_outdoors", "Manual Transmission" ],
    [ "special_skills", "Driving (Automatic)" ] => [ "sports_outdoors", "Driver's License" ],
    [ "special_skills", "Motorcycle" ] => [ "sports_outdoors", "Motorcycle" ],
    [ "special_skills", "Swimming" ] => [ "sports_outdoors", "Swimming" ],
    [ "special_skills", "Scuba Diving" ] => [ "sports_outdoors", "Scuba Diving" ],
    [ "special_skills", "Roller Skating" ] => [ "sports_outdoors", "Roller Skating" ],
    [ "special_skills", "Ice Skating" ] => [ "sports_outdoors", "Ice Skating" ],
    [ "special_skills", "Skiing" ] => [ "sports_outdoors", "Skiing" ],
    [ "special_skills", "Snowboarding" ] => [ "sports_outdoors", "Snowboarding" ],
    [ "special_skills", "Rock Climbing" ] => [ "sports_outdoors", "Rock Climbing" ],
    [ "special_skills", "Yoga" ] => [ "sports_outdoors", "Yoga" ],
    [ "special_skills", "Archery" ] => [ "combat_movement", "Archery" ],
    [ "special_skills", "Shooting (Firearms)" ] => [ "combat_movement", "Firearms Handling" ],
    [ "special_skills", "Sewing/Costume Making" ] => [ "special_skills", "Sewing / Costume Making" ],
    [ "special_skills", "Makeup Artistry" ] => [ "special_skills", "Stage Makeup" ]
  }.freeze

  # Off the list with nowhere to go: kept as the performer's own. Some were
  # split in two and nobody can say which the performer meant (Horseback
  # Riding is now English or Western; Narration is audiobooks or
  # documentaries; Wrestling is pro or amateur; Fire Performance is
  # spinning, eating, or breathing).
  OWN = [
    [ "languages", "English" ], [ "languages", "BSL (British Sign Language)" ],
    [ "accents_dialects", "Spanish (Latin America)" ],
    [ "dance_styles", "Waltz" ],
    [ "voice_types", "Voice Acting" ], [ "voice_types", "Voice-Over" ], [ "voice_types", "Narration" ],
    [ "magic_illusion", "Sleight of Hand" ], [ "magic_illusion", "Street Magic" ],
    [ "circus_physical", "Fire Performance" ],
    [ "combat_movement", "Martial Arts (General)" ], [ "combat_movement", "Historical Combat" ], [ "combat_movement", "Wrestling" ],
    [ "technical_skills", "Puppetry" ], [ "technical_skills", "Object Manipulation" ],
    [ "special_skills", "Bicycle Tricks" ], [ "special_skills", "Horseback Riding" ], [ "special_skills", "Pilates" ],
    [ "special_skills", "Sign Language Interpretation" ]
  ].freeze

  def up
    counts = { moved: 0, own: 0, merged: 0 }
    MOVES.each { |from, to| refile(from, to, counts, :moved) }
    OWN.each { |from| refile(from, [ OWN_CATEGORY, from.last ], counts, :own) }
    say "Skills refiled: #{counts[:moved]} to their new place, #{counts[:own]} kept as the performer's own, #{counts[:merged]} that a profile already had"
  end

  # The old list is gone from the app, and two skills merged into one
  # cannot be told apart again.
  def down; end

  private

  def refile((category, name), (new_category, new_name), counts, kind)
    Skill.where(category: category, skill_name: name).find_each do |skill|
      twin = Skill.where(profileable_type: skill.profileable_type, profileable_id: skill.profileable_id,
                         category: new_category, skill_name: new_name).where.not(id: skill.id).first
      if twin.nil?
        skill.update_columns(category: new_category, skill_name: new_name)
        counts[kind] += 1
      elsif ([ twin.position, twin.id ] <=> [ skill.position, skill.id ]).negative?
        # The profile already has it, placed earlier: that one stays.
        skill.delete
        counts[:merged] += 1
      else
        twin.delete
        skill.update_columns(category: new_category, skill_name: new_name)
        counts[:merged] += 1
      end
    end
  end
end
