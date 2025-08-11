require 'discordrb'
require 'json'
require 'date'
require 'chronic'
require 'dotenv/load'
require 'logger'

class ReminderBot
  def initialize(token, allowed_channel_id = nil)
    @bot = Discordrb::Commands::CommandBot.new(token: token, prefix: '!')
    @events_file = 'events.json'
    @events = load_events
    @allowed_channel_id = allowed_channel_id
    
    setup_commands
    setup_scheduler
  end

  def run
    @bot.run
  end

  private

  def load_events
    if File.exist?(@events_file)
      JSON.parse(File.read(@events_file))
    else
      {}
    end
  rescue JSON::ParserError
    {}
  end

  def save_events
    File.write(@events_file, JSON.pretty_generate(@events))
  end

  def setup_commands
    # Create event command
    @bot.command(:create_event, description: 'Create a new event reminder') do |event, *args|
      # Check if channel is restricted
      unless channel_allowed?(event.channel.id)
        event.respond "❌ This bot only works in the designated channel."
        next
      end

      if args.length < 3
        event.respond "Usage: `!create_event <name> <description> <date_time> [recurrence] [image_url]`\n" \
                     "Recurrence options: weekly, monthly, yearly, semi-yearly\n" \
                     "Date format examples: '2025-08-15 14:30', 'tomorrow 3pm', 'next friday 10am'"
        next
      end

      name = args[0]
      description = args[1]
      date_string = args[2]
      recurrence = args[3]&.downcase
      image_url = args[4]

      # Parse date
      begin
        parsed_date = Chronic.parse(date_string)
        if parsed_date.nil?
          parsed_date = DateTime.parse(date_string)
        end
      rescue ArgumentError
        event.respond "Invalid date format. Try formats like '2025-08-15 14:30', 'tomorrow 3pm', or 'next friday 10am'"
        next
      end

      # Validate recurrence
      valid_recurrences = ['weekly', 'biweekly', 'monthly', 'yearly', 'semi-yearly']
      if recurrence && !valid_recurrences.include?(recurrence)
        event.respond "Invalid recurrence. Options: #{valid_recurrences.join(', ')}"
        next
      end

      event_id = generate_event_id
      
      @events[event_id] = {
        'name' => name,
        'description' => description,
        'date_time' => parsed_date.iso8601,
        'recurrence' => recurrence,
        'image_url' => image_url,
        'channel_id' => event.channel.id,
        'creator_id' => event.user.id,
        'created_at' => DateTime.now.iso8601
      }

      save_events

      embed = create_event_embed(@events[event_id], event_id)
      event.respond(embed: embed)
      event.respond "Event '#{name}' created with ID: #{event_id}"
    end

    # List events command
    @bot.command(:list_events, description: 'List all events in this channel') do |event|
      # Check if channel is restricted
      unless channel_allowed?(event.channel.id)
        event.respond "❌ This bot only works in the designated channel."
        next
      end

      channel_events = @events.select { |_, e| e['channel_id'] == event.channel.id }
      
      if channel_events.empty?
        event.respond "No events found in this channel."
        next
      end

      embeds = []
      channel_events.each do |event_id, event_data|
        embeds << create_event_embed(event_data, event_id)
      end

      embeds.each { |embed| event.respond(embed: embed) }
    end

    # Edit event command
    @bot.command(:edit_event, description: 'Edit an existing event') do |event, event_id, field, *value|
      # Check if channel is restricted
      unless channel_allowed?(event.channel.id)
        event.respond "❌ This bot only works in the designated channel."
        next
      end

      unless @events.key?(event_id)
        event.respond "Event with ID '#{event_id}' not found."
        next
      end

      event_data = @events[event_id]
      
      # Check if user is the creator
      unless event_data['creator_id'] == event.user.id
        event.respond "You can only edit events you created."
        next
      end

      value_str = value.join(' ')
      
      case field.downcase
      when 'name'
        event_data['name'] = value_str
      when 'description'
        event_data['description'] = value_str
      when 'date', 'datetime'
        begin
          parsed_date = Chronic.parse(value_str)
          if parsed_date.nil?
            parsed_date = DateTime.parse(value_str)
          end
          event_data['date_time'] = parsed_date.iso8601
        rescue ArgumentError
          event.respond "Invalid date format."
          next
        end
      when 'recurrence'
        valid_recurrences = ['weekly', 'biweekly', 'monthly', 'yearly', 'semi-yearly', 'none', '']
        if valid_recurrences.include?(value_str.downcase)
          event_data['recurrence'] = value_str.downcase == 'none' ? nil : value_str.downcase
        else
          event.respond "Invalid recurrence. Options: weekly, biweekly, monthly, yearly, semi-yearly, none"
          next
        end
      when 'image', 'image_url'
        event_data['image_url'] = value_str.empty? ? nil : value_str
      else
        event.respond "Invalid field. Options: name, description, date, recurrence, image"
        next
      end

      save_events
      
      embed = create_event_embed(event_data, event_id)
      event.respond(embed: embed)
      event.respond "Event '#{event_data['name']}' updated successfully!"
    end

    # Delete event command
    @bot.command(:delete_event, description: 'Delete an event') do |event, event_id|
      # Check if channel is restricted
      unless channel_allowed?(event.channel.id)
        event.respond "❌ This bot only works in the designated channel."
        next
      end

      unless @events.key?(event_id)
        event.respond "Event with ID '#{event_id}' not found."
        next
      end

      event_data = @events[event_id]
      
      # Check if user is the creator
      unless event_data['creator_id'] == event.user.id
        event.respond "You can only delete events you created."
        next
      end

      event_name = event_data['name']
      @events.delete(event_id)
      save_events

      event.respond "Event '#{event_name}' deleted successfully!"
    end

    # Help command
    @bot.command(:reminder_help, description: 'Show help for reminder bot') do |event|
      # Check if channel is restricted
      unless channel_allowed?(event.channel.id)
        event.respond "❌ This bot only works in the designated channel."
        next
      end

      help_text = <<~HELP
        **Reminder Bot Commands:**
        
        `!create_event <name> <description> <date_time> [recurrence] [image_url]`
        - Create a new event reminder
        - Recurrence: weekly, monthly, yearly, semi-yearly
        - Date examples: '2025-08-15 14:30', 'tomorrow 3pm', 'next friday 10am'
        
        `!list_events`
        - List all events in current channel
        
        `!edit_event <event_id> <field> <new_value>`
        - Edit an event (only creator can edit)
        - Fields: name, description, date, recurrence, image
        
        `!delete_event <event_id>`
        - Delete an event (only creator can delete)
        
        `!reminder_help`
        - Show this help message
      HELP
      
      event.respond help_text
    end
  end

  def channel_allowed?(channel_id)
    # If no channel restriction is set, allow all channels
    return true if @allowed_channel_id.nil?
    
    # Check if current channel matches the allowed channel
    channel_id == @allowed_channel_id
  end

  def setup_scheduler
    Thread.new do
      loop do
        check_and_send_reminders
        sleep 60 # Check every minute
      end
    end
  end

  def check_and_send_reminders
    current_time = DateTime.now
    
    @events.each do |event_id, event_data|
      event_time = DateTime.parse(event_data['date_time'])
      
      # Check if it's time for the reminder (within 1 minute)
      if (current_time - event_time).abs * 24 * 60 <= 1
        send_reminder(event_id, event_data)
        
        # Handle recurrence
        if event_data['recurrence']
          next_date = calculate_next_occurrence(event_time, event_data['recurrence'])
          @events[event_id]['date_time'] = next_date.iso8601
          save_events
        else
          # Remove one-time events after they fire
          @events.delete(event_id)
          save_events
        end
      end
    end
  end

  def send_reminder(event_id, event_data)
    channel = @bot.channel(event_data['channel_id'])
    return unless channel

    embed = create_event_embed(event_data, event_id)
    embed.title = "🔔 REMINDER: #{event_data['name']}"
    embed.color = 0xFF0000 # Red color for reminders

    channel.send_embed do |e|
      e.title = embed.title
      e.description = embed.description
      e.color = embed.color
      e.fields = embed.fields
      e.image = embed.image if embed.image
      e.timestamp = embed.timestamp
    end

    # Mention the creator
    creator = @bot.user(event_data['creator_id'])
    channel.send_message("<@#{event_data['creator_id']}> Your reminder is due!")
  end

  def calculate_next_occurrence(date, recurrence)
    case recurrence
    when 'weekly'
      date + 7
    when 'biweekly'
      date + 14
    when 'monthly'
      date >> 1 # Add one month
    when 'yearly'
      date >> 12 # Add one year
    when 'semi-yearly'
      date >> 6 # Add six months
    else
      date
    end
  end

  def create_event_embed(event_data, event_id)
    embed = Discordrb::Webhooks::Embed.new
    embed.title = event_data['name']
    embed.description = event_data['description']
    embed.color = 0x00FF00 # Green color
    
    # Parse and format the date
    event_time = DateTime.parse(event_data['date_time'])
    embed.add_field(
      name: '📅 Date & Time',
      value: event_time.strftime('%B %d, %Y at %I:%M %p %Z'),
      inline: true
    )
    
    if event_data['recurrence']
      embed.add_field(
        name: '🔄 Recurrence',
        value: event_data['recurrence'].capitalize,
        inline: true
      )
    end
    
    embed.add_field(
      name: '🆔 Event ID',
      value: event_id,
      inline: true
    )
    
    if event_data['image_url'] && !event_data['image_url'].empty?
      embed.image = Discordrb::Webhooks::EmbedImage.new(url: event_data['image_url'])
    end
    
    embed.timestamp = Time.parse(event_data['created_at'])
    embed.footer = Discordrb::Webhooks::EmbedFooter.new(
      text: "Created by User ID: #{event_data['creator_id']}"
    )
    
    embed
  end

  def generate_event_id
    # Generate a unique 6-character ID
    loop do
      id = (0...6).map { ('A'..'Z').to_a[rand(26)] }.join
      return id unless @events.key?(id)
    end
  end
end

# Bot setup and initialization
if __FILE__ == $0
  # Load environment variables from .env file
  TOKEN = ENV['DISCORD_BOT_TOKEN']
  ALLOWED_CHANNEL_ID = ENV['ALLOWED_CHANNEL_ID']&.to_i
  
  if TOKEN.nil? || TOKEN.empty?
    puts "Error: DISCORD_BOT_TOKEN environment variable not set!"
    puts "Create a .env file with: DISCORD_BOT_TOKEN=your_token_here"
    exit 1
  end
  
  puts "Starting Reminder Bot..."
  if ALLOWED_CHANNEL_ID
    puts "Bot restricted to channel ID: #{ALLOWED_CHANNEL_ID}"
  else
    puts "Bot will work in all channels"
  end
  
  bot = ReminderBot.new(TOKEN, ALLOWED_CHANNEL_ID)
  
  # Graceful shutdown
  trap('INT') do
    puts "\nShutting down bot..."
    bot.instance_variable_get(:@bot).stop
    exit
  end
  
  bot.run
end