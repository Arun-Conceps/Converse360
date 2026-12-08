import { Module } from '@nestjs/common';
import { MessagingModule } from '../common/messaging/messaging.module';
import { InsightsController } from './insights.controller';
import { InsightsService } from './insights.service';

@Module({
  // ChannelSenderService: the CSAT request goes out on whatever channel
  // the conversation lives on.
  imports: [MessagingModule],
  controllers: [InsightsController],
  providers: [InsightsService],
})
export class InsightsModule {}
