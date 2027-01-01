FactoryBot.define do
  factory :link_preview do
    sequence(:url) { |n| "https://news.example.com/story-#{n}" }

    trait :fetched do
      status { :fetched }
      host { "news.example.com" }
      title { "Rail line approved" }
      description { "Parliament passed the bill on Tuesday." }
      fetched_at { Time.current }
    end
  end
end
